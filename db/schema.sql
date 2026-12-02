BEGIN;
SELECT pg_advisory_xact_lock(4612302);

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;
CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA public;
CREATE SCHEMA IF NOT EXISTS policyflow AUTHORIZATION policyflow_owner;
CREATE SCHEMA IF NOT EXISTS policyflow_vectors AUTHORIZATION policyflow_owner;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

SET LOCAL ROLE policyflow_owner;
SET LOCAL search_path = policyflow, public;

CREATE TABLE IF NOT EXISTS user_mapping (
  session_id text PRIMARY KEY CHECK (session_id ~ '^[0-9a-f]{64}$'),
  user_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  channel text NOT NULL CHECK (channel IN ('telegram', 'bruno')),
  telegram_user_id bigint UNIQUE CHECK (telegram_user_id > 0),
  demo_alias text UNIQUE,
  employee_role text NOT NULL DEFAULT 'employee',
  legal_entity text NOT NULL DEFAULT 'policyflow_demo',
  audience text NOT NULL DEFAULT 'employee',
  enabled boolean NOT NULL DEFAULT true,
  CHECK (
    (channel = 'telegram' AND telegram_user_id IS NOT NULL AND demo_alias IS NULL)
    OR (channel = 'bruno' AND telegram_user_id IS NULL AND demo_alias IS NOT NULL)
  )
);

CREATE OR REPLACE VIEW identity_lookup AS
SELECT session_id, user_id, channel, employee_role, legal_entity, audience
FROM user_mapping
WHERE enabled;

CREATE TABLE IF NOT EXISTS incoming_events (
  event_id text PRIMARY KEY CHECK (length(event_id) BETWEEN 1 AND 160),
  session_id text NOT NULL REFERENCES user_mapping(session_id),
  request_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  UNIQUE (request_id, session_id),
  received_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz,
  end_reason text CHECK (end_reason IN ('completed', 'needs_info', 'conflict', 'limit_reached')),
  CHECK ((ended_at IS NULL) = (end_reason IS NULL))
);

CREATE TABLE IF NOT EXISTS conversations (
  session_id text PRIMARY KEY REFERENCES user_mapping(session_id),
  intent text CHECK (intent IN ('policy_question', 'apply', 'claim_status')),
  benefit_type text CHECK (benefit_type IN ('parent_70', 'child_first')),
  claim_id uuid,
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '7 days')
);

CREATE TABLE IF NOT EXISTS settings (
  name text PRIMARY KEY,
  value text NOT NULL
);

CREATE TABLE IF NOT EXISTS repeat_counters (
  scope_id text NOT NULL,
  kind text NOT NULL CHECK (kind IN ('reask', 'resubmit', 'api_retry', 'answer_retry')),
  attempts integer NOT NULL DEFAULT 0,
  max_attempts integer NOT NULL CHECK (max_attempts >= 1),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (scope_id, kind),
  CHECK (attempts BETWEEN 0 AND max_attempts)
);

CREATE TABLE IF NOT EXISTS policy_documents (
  doc_id text NOT NULL,
  version text NOT NULL,
  title text NOT NULL,
  effective_from date NOT NULL,
  effective_to date,
  approval_status text NOT NULL CHECK (approval_status IN ('draft', 'approved', 'withdrawn')),
  legal_entity text NOT NULL,
  audience text NOT NULL,
  category text NOT NULL,
  source_ref text NOT NULL,
  active boolean NOT NULL DEFAULT false,
  activated_at timestamptz,
  PRIMARY KEY (doc_id, version),
  CHECK (effective_to IS NULL OR effective_to >= effective_from),
  CHECK (NOT active OR (approval_status = 'approved' AND activated_at IS NOT NULL))
);

CREATE UNIQUE INDEX IF NOT EXISTS one_active_document_version
ON policy_documents (doc_id) WHERE active;

CREATE TABLE IF NOT EXISTS policy_rules (
  benefit_type text NOT NULL CHECK (benefit_type IN ('parent_70', 'child_first')),
  policy_id text NOT NULL,
  version text NOT NULL,
  year_offset integer NOT NULL CHECK (year_offset >= 0),
  amount integer NOT NULL CHECK (amount >= 0),
  required_evidence text NOT NULL,
  PRIMARY KEY (benefit_type, policy_id, version),
  FOREIGN KEY (policy_id, version) REFERENCES policy_documents(doc_id, version)
);

CREATE TABLE IF NOT EXISTS policyflow_vectors.policy_chunks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  text text NOT NULL CHECK (btrim(text) <> ''),
  metadata jsonb NOT NULL CHECK (jsonb_typeof(metadata) = 'object'),
  embedding vector(1536) NOT NULL,
  doc_id text GENERATED ALWAYS AS (metadata->>'doc_id') STORED NOT NULL,
  version text GENERATED ALWAYS AS (metadata->>'version') STORED NOT NULL,
  clause text GENERATED ALWAYS AS (metadata->>'clause') STORED NOT NULL,
  part integer GENERATED ALWAYS AS (coalesce((metadata->>'part')::integer, 1)) STORED
    CHECK (part >= 1),
  content_hash text GENERATED ALWAYS AS (encode(digest(text, 'sha256'), 'hex')) STORED,
  UNIQUE (doc_id, version, clause, part),
  FOREIGN KEY (doc_id, version) REFERENCES policy_documents(doc_id, version)
);

CREATE TABLE IF NOT EXISTS claim_states (
  status text PRIMARY KEY
);

CREATE TABLE IF NOT EXISTS claim_transitions (
  from_status text REFERENCES claim_states(status),
  to_status text REFERENCES claim_states(status),
  PRIMARY KEY (from_status, to_status)
);

CREATE TABLE IF NOT EXISTS claims (
  claim_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id text NOT NULL REFERENCES user_mapping(session_id),
  benefit_type text NOT NULL CHECK (benefit_type IN ('parent_70', 'child_first')),
  eligible_year integer,
  status text NOT NULL DEFAULT 'checking' REFERENCES claim_states(status),
  amount integer CHECK (amount >= 0),
  policy_id text,
  policy_version text,
  evidence_status text NOT NULL DEFAULT 'pending' CHECK (evidence_status IN ('pending', 'verified')),
  evidence_event_id text,
  evidence_ref text,
  decision text CHECK (decision IN ('approve', 'reject')),
  decision_event_id text,
  approved_at timestamptz,
  rejection_code text,
  scheduled_pay_date date,
  last_request_id uuid NOT NULL,
  last_execution_id text NOT NULL CHECK (length(last_execution_id) BETWEEN 1 AND 64),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (last_request_id, session_id) REFERENCES incoming_events(request_id, session_id),
  FOREIGN KEY (benefit_type, policy_id, policy_version)
    REFERENCES policy_rules(benefit_type, policy_id, version),
  CHECK (status IN ('checking', 'ineligible') OR
         (eligible_year IS NOT NULL AND amount IS NOT NULL AND
          policy_id IS NOT NULL AND policy_version IS NOT NULL)),
  CHECK (status NOT IN ('pending_hr', 'waiting_schedule', 'payment_scheduled', 'rejected') OR
         (evidence_status = 'verified' AND evidence_event_id IS NOT NULL)),
  CHECK (CASE status
    WHEN 'rejected' THEN decision IS NOT DISTINCT FROM 'reject'
    WHEN 'waiting_schedule' THEN decision IS NOT DISTINCT FROM 'approve'
    WHEN 'payment_scheduled' THEN decision IS NOT DISTINCT FROM 'approve'
    ELSE decision IS NULL
  END),
  CHECK (CASE decision
    WHEN 'approve' THEN decision_event_id IS NOT NULL AND approved_at IS NOT NULL AND rejection_code IS NULL
    WHEN 'reject' THEN decision_event_id IS NOT NULL AND approved_at IS NULL AND rejection_code IS NOT NULL
    ELSE decision_event_id IS NULL AND approved_at IS NULL AND rejection_code IS NULL
  END),
  CHECK ((status = 'payment_scheduled') = (scheduled_pay_date IS NOT NULL)),
  CHECK (scheduled_pay_date IS NULL OR
         date_trunc('month', scheduled_pay_date::timestamp) =
         date_trunc('month', approved_at AT TIME ZONE 'Asia/Seoul') + interval '1 month')
);

CREATE INDEX IF NOT EXISTS claims_by_session ON claims (session_id, claim_id);
CREATE UNIQUE INDEX IF NOT EXISTS unique_evidence_event
ON claims (evidence_event_id) WHERE evidence_event_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS unique_decision_event
ON claims (decision_event_id) WHERE decision_event_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS claim_events (
  event_id text PRIMARY KEY,
  claim_id uuid NOT NULL REFERENCES claims(claim_id),
  request_id uuid NOT NULL REFERENCES incoming_events(request_id),
  execution_id text NOT NULL,
  stage text NOT NULL,
  result text NOT NULL,
  error_code text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS claim_status_history (
  change_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  claim_id uuid NOT NULL REFERENCES claims(claim_id),
  request_id uuid NOT NULL REFERENCES incoming_events(request_id),
  execution_id text NOT NULL,
  from_status text REFERENCES claim_states(status),
  to_status text NOT NULL REFERENCES claim_states(status),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION guard_claim_status()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, policyflow AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'checking' THEN
      RAISE EXCEPTION 'CLAIM_MUST_START_CHECKING' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.status <> OLD.status AND NOT EXISTS (
    SELECT FROM claim_transitions WHERE from_status = OLD.status AND to_status = NEW.status
  ) THEN
    RAISE EXCEPTION 'CLAIM_TRANSITION_NOT_ALLOWED' USING ERRCODE = '23514';
  END IF;

  IF OLD.decision IS NOT NULL AND
     (NEW.decision, NEW.decision_event_id, NEW.approved_at, NEW.rejection_code)
     IS DISTINCT FROM
     (OLD.decision, OLD.decision_event_id, OLD.approved_at, OLD.rejection_code) THEN
    RAISE EXCEPTION 'CLAIM_DECISION_IMMUTABLE' USING ERRCODE = '23514';
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION record_claim_status()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.status = NEW.status THEN
    RETURN NEW;
  END IF;

  INSERT INTO claim_status_history (
    claim_id, request_id, execution_id, from_status, to_status
  ) VALUES (
    NEW.claim_id, NEW.last_request_id, NEW.last_execution_id,
    CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_claim_status ON claims;
CREATE TRIGGER guard_claim_status BEFORE INSERT OR UPDATE ON claims
FOR EACH ROW EXECUTE FUNCTION guard_claim_status();

DROP TRIGGER IF EXISTS record_claim_status ON claims;
CREATE TRIGGER record_claim_status AFTER INSERT OR UPDATE ON claims
FOR EACH ROW EXECUTE FUNCTION record_claim_status();

GRANT USAGE ON SCHEMA policyflow TO policyflow_ingress, policyflow_app, policyflow_search, policyflow_ingest;
GRANT USAGE ON SCHEMA policyflow_vectors TO policyflow_search, policyflow_ingest;

GRANT SELECT ON identity_lookup TO policyflow_ingress;
GRANT SELECT, INSERT ON incoming_events TO policyflow_ingress;
GRANT SELECT, UPDATE (ended_at, end_reason) ON incoming_events TO policyflow_app;
GRANT SELECT, INSERT, UPDATE ON conversations, claims, repeat_counters TO policyflow_app;
GRANT SELECT, INSERT ON claim_events TO policyflow_app;
GRANT SELECT ON claim_status_history, claim_transitions, settings, policy_rules, policy_documents TO policyflow_app;
GRANT SELECT ON policy_documents, policy_rules, policyflow_vectors.policy_chunks TO policyflow_search;
GRANT SELECT, INSERT, UPDATE ON policy_documents TO policyflow_ingest;
GRANT SELECT ON policy_rules TO policyflow_ingest;
GRANT SELECT, INSERT, DELETE ON policyflow_vectors.policy_chunks TO policyflow_ingest;

COMMIT;
