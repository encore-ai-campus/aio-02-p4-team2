BEGIN;
SET LOCAL ROLE policyflow_owner;

-- A separate index preserves existing OpenAI versions during KURE re-indexing.
CREATE TABLE IF NOT EXISTS policyflow_vectors.kure_chunks (
  LIKE policyflow_vectors.policy_chunks INCLUDING ALL,
  FOREIGN KEY (doc_id, version) REFERENCES policyflow.policy_documents(doc_id, version)
);
GRANT SELECT ON policyflow_vectors.kure_chunks TO policyflow_search;
GRANT SELECT, INSERT, DELETE ON policyflow_vectors.kure_chunks TO policyflow_ingest;

CREATE OR REPLACE VIEW policyflow_vectors.indexed_policy_text WITH (security_invoker = true) AS
SELECT doc_id, version, clause, part, text FROM policyflow_vectors.policy_chunks
UNION
SELECT doc_id, version, clause, part, text FROM policyflow_vectors.kure_chunks;
GRANT SELECT ON policyflow_vectors.indexed_policy_text TO policyflow_ingest;

CREATE OR REPLACE FUNCTION policyflow.replace_policy_document(p_doc jsonb, p_chunks jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, policyflow, policyflow_vectors, public
AS $$
DECLARE
  doc_key text := p_doc->>'doc_id';
  revision text := p_doc->>'version';
  source_model text := coalesce(p_doc->>'embedding_model', 'text-embedding-3-large');
  target_table text;
  reference_date date;
  expected_count integer;
  saved_count integer;
  active_at_reference boolean;
  superseded boolean;
  revision_number numeric[] := string_to_array(substring(revision FROM '^[vV]?([0-9]+(?:\.[0-9]+)*)(?:[-+][a-zA-Z0-9_.+-]+)?$'), '.')::numeric[];
BEGIN
  IF doc_key IS NULL OR revision IS NULL OR p_doc->>'approval_status' IS DISTINCT FROM 'approved'
     OR jsonb_typeof(p_chunks) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'INVALID_POLICY_DOCUMENT';
  END IF;
  expected_count := jsonb_array_length(p_chunks);
  IF expected_count = 0 THEN
    RAISE EXCEPTION 'MISSING_POLICY_CHUNKS';
  END IF;

  target_table := CASE source_model WHEN 'text-embedding-3-large' THEN 'policy_chunks'
    WHEN 'kure-v1@713cb98d202144a8b153da9fe023a4304a7fd097' THEN 'kure_chunks' END;
  IF target_table IS NULL THEN RAISE EXCEPTION 'UNKNOWN_EMBEDDING_MODEL'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(doc_key, 0));
  SELECT value::date INTO STRICT reference_date FROM settings WHERE name = CASE WHEN p_doc->>'legal_entity' = 'SME-01'
    THEN 'gaonwork_simulation_date' ELSE 'demo_business_date' END;
  active_at_reference := reference_date BETWEEN (p_doc->>'effective_from')::date
    AND coalesce((p_doc->>'effective_to')::date, 'infinity'::date);

  -- An approved older file can be indexed again while the latest approved revision stays active.
  SELECT EXISTS (
    SELECT FROM policy_documents current_doc
    CROSS JOIN LATERAL (VALUES (string_to_array(
      substring(current_doc.version FROM '^[vV]?([0-9]+(?:\.[0-9]+)*)(?:[-+][a-zA-Z0-9_.+-]+)?$'),
      '.')::numeric[])) current_revision(version_number)
    WHERE current_doc.doc_id = doc_key AND current_doc.active AND current_doc.version <> revision
      AND (current_doc.effective_from > (p_doc->>'effective_from')::date
        OR current_revision.version_number > revision_number
        OR (current_doc.effective_from = (p_doc->>'effective_from')::date
            AND NOT coalesce(current_revision.version_number < revision_number, false)))
  ) INTO superseded;

  IF EXISTS (
    SELECT FROM policy_rules previous WHERE previous.policy_id = doc_key
      AND NOT EXISTS (
        SELECT FROM policy_rules current_rule
        WHERE current_rule.policy_id = doc_key AND current_rule.version = revision
          AND current_rule.benefit_type = previous.benefit_type
      )
  ) THEN
    RETURN jsonb_build_object('status', 'conflict', 'code', 'policy_rule_version',
      'doc_id', doc_key, 'version', revision, 'chunks', 0);
  END IF;

  SELECT count(*) INTO saved_count FROM indexed_policy_text WHERE doc_id = doc_key AND version = revision;
  IF saved_count > 0 AND (
    saved_count <> expected_count OR EXISTS (
      SELECT FROM indexed_policy_text c
      WHERE c.doc_id = doc_key AND c.version = revision AND NOT EXISTS (
        SELECT FROM jsonb_array_elements(p_chunks) AS i
        WHERE i->>'clause' = c.clause AND (i->>'part')::integer = c.part AND i->>'text' = c.text
      )
    ) OR EXISTS (
      SELECT FROM policy_documents d WHERE d.doc_id = doc_key AND d.version = revision
        AND ROW(d.title, d.effective_from, d.effective_to, d.approval_status, d.legal_entity, d.audience, d.category)
          IS DISTINCT FROM ROW(p_doc->>'title', (p_doc->>'effective_from')::date, (p_doc->>'effective_to')::date,
            p_doc->>'approval_status', p_doc->>'legal_entity', p_doc->>'audience', p_doc->>'category')
    )
  ) THEN
    RETURN jsonb_build_object('status', 'conflict', 'code', 'revision_changed',
      'doc_id', doc_key, 'version', revision, 'chunks', 0);
  END IF;

  INSERT INTO policy_documents (
    doc_id, version, title, effective_from, effective_to, approval_status,
    legal_entity, audience, category, source_ref
  ) VALUES (
    doc_key, revision, p_doc->>'title', (p_doc->>'effective_from')::date, (p_doc->>'effective_to')::date,
    'approved', p_doc->>'legal_entity', p_doc->>'audience', p_doc->>'category', p_doc->>'source_ref'
  ) ON CONFLICT (doc_id, version) DO UPDATE SET
    title = excluded.title, effective_from = excluded.effective_from, effective_to = excluded.effective_to,
    approval_status = excluded.approval_status, legal_entity = excluded.legal_entity, audience = excluded.audience,
    category = excluded.category, source_ref = excluded.source_ref;

  EXECUTE format('DELETE FROM policyflow_vectors.%I WHERE doc_id = $1 AND version = $2', target_table)
    USING doc_key, revision;
  EXECUTE format($insert$
    INSERT INTO policyflow_vectors.%I (text, metadata, embedding)
    SELECT i->>'text', jsonb_build_object(
      'doc_id', $1, 'version', $2, 'clause', i->>'clause', 'part', (i->>'part')::integer,
      'embedding_model', $3, 'native_dimensions', $4, 'storage_dimensions', 1536, 'tokens', i->'tokens', 'display_text', i->'display_text'
    ), (i->>'embedding')::vector(1536)
    FROM jsonb_array_elements($5) AS i
  $insert$, target_table) USING doc_key, revision, source_model,
    CASE WHEN target_table = 'kure_chunks' THEN 1024 ELSE 1536 END, p_chunks;
  GET DIAGNOSTICS saved_count = ROW_COUNT;
  IF saved_count <> expected_count THEN
    RAISE EXCEPTION 'POLICY_CHUNK_COUNT_MISMATCH';
  END IF;

  IF active_at_reference AND NOT superseded THEN
    UPDATE policy_documents SET active = false
    WHERE doc_id = doc_key AND version <> revision AND active;
    UPDATE policy_documents SET active = true, activated_at = coalesce(activated_at, now())
    WHERE doc_id = doc_key AND version = revision;
  END IF;

  RETURN jsonb_build_object('status', CASE WHEN active_at_reference AND NOT superseded THEN 'active' ELSE 'staged' END,
    'doc_id', doc_key, 'version', revision, 'chunks', saved_count)
    || CASE WHEN active_at_reference AND superseded THEN '{"code":"superseded_revision"}'::jsonb ELSE '{}'::jsonb END;
END;
$$;

CREATE OR REPLACE FUNCTION policyflow.find_policy_evidence(
  query_vector public.vector,
  reference_date date,
  caller_entity text,
  caller_audience text,
  required_benefit text
)
RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, policyflow, policyflow_vectors, public
AS $$
  WITH visible AS MATERIALIZED (
    SELECT d.* FROM policy_documents d
    WHERE d.active AND d.approval_status = 'approved'
      AND d.legal_entity = caller_entity AND d.audience = caller_audience
      AND reference_date BETWEEN d.effective_from AND coalesce(d.effective_to, 'infinity'::date)
      AND (required_benefit IS NULL OR EXISTS (
        SELECT FROM policy_rules r WHERE r.policy_id = d.doc_id AND r.benefit_type = required_benefit
      ))
  ), version_conflict AS (
    SELECT EXISTS (
      SELECT FROM visible d JOIN policy_rules previous ON previous.policy_id = d.doc_id
      WHERE (required_benefit IS NULL OR previous.benefit_type = required_benefit)
        AND NOT EXISTS (
          SELECT FROM policy_rules current_rule WHERE current_rule.policy_id = d.doc_id
            AND current_rule.version = d.version AND current_rule.benefit_type = previous.benefit_type
        )
    ) AS found
  ), candidates AS MATERIALIZED (
    SELECT d.doc_id, d.title, d.version, c.clause, c.text AS body, d.source_ref, c.part, c.content_hash,
      CASE WHEN required_benefit IS NULL THEN c.embedding <=> query_vector ELSE 0::double precision END AS distance
    FROM visible d JOIN policy_chunks c USING (doc_id, version)
    WHERE c.metadata->>'embedding_model' = 'text-embedding-3-large'
      AND (required_benefit IS NULL OR
        c.clause = CASE required_benefit WHEN 'parent_70' THEN '제1조' WHEN 'child_first' THEN '제2조' END)
    ORDER BY distance, d.doc_id, c.clause, c.part
    LIMIT 10
  ), unique_clauses AS (
    SELECT DISTINCT ON (doc_id, version, clause) *
    FROM candidates ORDER BY doc_id, version, clause, distance, part
  ), unique_content AS (
    SELECT DISTINCT ON (content_hash) *
    FROM unique_clauses ORDER BY content_hash, distance, doc_id, clause, part
  ), best AS (
    SELECT doc_id, title, version, clause, body, source_ref, 1 - distance AS score
    FROM unique_content WHERE 1 - distance >= 0.55
    ORDER BY distance, doc_id, clause
    LIMIT 4
  ), result AS (
    SELECT coalesce(jsonb_agg(to_jsonb(best) ORDER BY score DESC, doc_id, clause), '[]'::jsonb) AS evidence,
      CASE WHEN count(DISTINCT version) = 1 THEN min(version) END AS policy_version FROM best
  )
  SELECT CASE WHEN version_conflict.found THEN
    jsonb_build_object('status', 'conflict', 'policy_version', NULL, 'data', '{}'::jsonb,
      'evidence', '[]'::jsonb, 'message', '규정 버전을 확인해 주세요.')
  ELSE
    jsonb_build_object(
      'status', CASE WHEN jsonb_array_length(evidence) > 0 THEN 'ok' ELSE 'no_evidence' END,
      'policy_version', policy_version, 'data', jsonb_build_object('policy_version', policy_version),
      'evidence', evidence,
      'message', CASE WHEN jsonb_array_length(evidence) = 0 THEN '인사팀에서 규정을 확인해 주세요.' ELSE '' END
    )
  END FROM result CROSS JOIN version_conflict;
$$;

-- WF00 calls this KURE-only path. The prior five-argument OpenAI interface is independent.
CREATE OR REPLACE FUNCTION policyflow.find_gaonwork_evidence(
  query_vector public.vector, reference_date date, caller_entity text, caller_audience text, requested jsonb
) RETURNS jsonb LANGUAGE sql STABLE
SET search_path = pg_catalog, policyflow, policyflow_vectors, public AS $$
  WITH visible AS MATERIALIZED (
    SELECT d.doc_id, d.version, d.title, d.source_ref FROM policy_documents d
    WHERE d.active AND d.approval_status = 'approved' AND d.legal_entity = caller_entity
      AND caller_entity = 'SME-01' AND caller_audience = 'employee' AND d.audience = caller_audience
      AND reference_date BETWEEN d.effective_from AND coalesce(d.effective_to,'infinity'::date)
  ), candidates AS (
    SELECT d.*, c.clause, c.part, c.text AS body, 1 - (c.embedding <=> query_vector) AS score,
      d.doc_id || ':' || c.clause AS ref
    FROM visible d JOIN kure_chunks c USING (doc_id,version)
    WHERE c.metadata->>'embedding_model' = 'kure-v1@713cb98d202144a8b153da9fe023a4304a7fd097'
  ), unique_candidates AS (
    SELECT DISTINCT ON (ref) * FROM candidates ORDER BY ref,score DESC,part
  ), semantic AS (
    SELECT * FROM unique_candidates ORDER BY score DESC,ref LIMIT 4
  ), selected AS (
    SELECT * FROM semantic
    UNION ALL
    SELECT * FROM unique_candidates u WHERE requested ? u.ref AND NOT EXISTS (SELECT FROM semantic s WHERE s.ref = u.ref)
  ), expanded AS (
    -- Rank by the best chunk, then return the original clause in document order.
    SELECT s.doc_id, s.version, s.title, s.source_ref, s.clause, s.part,
      clause_text.body, s.score, s.ref
    FROM selected s CROSS JOIN LATERAL (
      SELECT string_agg(coalesce(c.metadata->>'display_text',
        CASE WHEN c.part = 1 THEN c.text ELSE E'\n' || substr(c.text, strpos(c.text, E'\n') + 1) END),
        '' ORDER BY c.part) AS body
      FROM kure_chunks c
      WHERE (c.doc_id, c.version, c.clause) = (s.doc_id, s.version, s.clause)
        AND c.metadata->>'embedding_model' = 'kure-v1@713cb98d202144a8b153da9fe023a4304a7fd097'
    ) clause_text
  ), result AS (
    SELECT coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.score DESC,s.ref)
      FROM expanded s JOIN semantic ranked_row USING (ref)),'[]') AS ranked,
      coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY score DESC,ref) FROM expanded a WHERE requested ? ref),'[]') AS evidence
  )
  -- A weak query can only reach the verifier when at least one source meets the semantic cutoff.
  SELECT jsonb_build_object(
    'status', CASE WHEN jsonb_array_length(evidence)>0 OR (ranked->0->>'score')::float >= 0.55
                    THEN 'ok' ELSE 'no_evidence' END,
    'evidence',evidence,'ranked',ranked
  ) FROM result;
$$;
REVOKE ALL ON FUNCTION policyflow.find_gaonwork_evidence(public.vector,date,text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION policyflow.find_gaonwork_evidence(public.vector,date,text,text,jsonb) TO policyflow_search;

REVOKE ALL ON FUNCTION policyflow.replace_policy_document(jsonb, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION policyflow.find_policy_evidence(public.vector, date, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION policyflow.replace_policy_document(jsonb, jsonb) TO policyflow_ingest;
GRANT EXECUTE ON FUNCTION policyflow.find_policy_evidence(public.vector, date, text, text, text) TO policyflow_search;
GRANT SELECT ON policyflow.settings TO policyflow_ingest;
REVOKE CREATE ON SCHEMA policyflow_vectors FROM policyflow_ingest;

COMMIT;
