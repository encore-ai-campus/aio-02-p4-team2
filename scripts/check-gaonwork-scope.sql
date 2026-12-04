-- Run in the simulation policyflow database after WF05. Read-only, with the workflow search role.
BEGIN READ ONLY;
SET LOCAL ROLE policyflow_search;
WITH trials(label,entity,audience,asof,allowed) AS (
  VALUES ('simulation_employee','SME-01','employee',date '2027-01-01',true),
         ('alternate_entity','policyflow_demo','employee',date '2027-01-01',false),
         ('other_entity','lab_other','employee',date '2027-01-01',false),
         ('other_audience','SME-01','external',date '2027-01-01',false),
         ('before_effective','SME-01','employee',date '2026-12-31',false)
), real_vector AS (
  SELECT embedding FROM policyflow_vectors.policy_chunks WHERE doc_id='gaonwork_admin' AND clause='제1조' LIMIT 1
), replies AS (
  SELECT label, allowed, policyflow.find_gaonwork_evidence(
    embedding, asof, entity, audience, '["gaonwork_admin:제1조"]'::jsonb
  ) AS response FROM trials CROSS JOIN real_vector
)
SELECT label, response->>'status' AS status, jsonb_array_length(response->'evidence') AS citations,
  jsonb_array_length(response->'ranked') AS visible_candidates,
  (response->>'status' = CASE WHEN allowed THEN 'ok' ELSE 'no_evidence' END AND
   (allowed OR (response->'evidence' = '[]' AND response->'ranked' = '[]'))) AS matched
FROM replies ORDER BY label;
ROLLBACK;
