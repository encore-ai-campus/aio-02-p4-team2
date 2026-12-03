BEGIN;
SELECT pg_advisory_xact_lock(4612302);
SET LOCAL ROLE policyflow_owner;
SET LOCAL search_path = policyflow, public;

INSERT INTO claim_states (status) VALUES
  ('checking'), ('ineligible'), ('waiting_evidence'), ('pending_hr'),
  ('rejected'), ('waiting_schedule'), ('payment_scheduled')
ON CONFLICT DO NOTHING;

INSERT INTO claim_transitions (from_status, to_status) VALUES
  ('checking', 'ineligible'),
  ('checking', 'waiting_evidence'),
  ('waiting_evidence', 'pending_hr'),
  ('pending_hr', 'rejected'),
  ('pending_hr', 'waiting_schedule'),
  ('waiting_schedule', 'payment_scheduled')
ON CONFLICT DO NOTHING;

INSERT INTO settings (name, value) VALUES
  ('demo_business_date', '2026-12-01'),
  ('gaonwork_simulation_date', '2027-01-01'),
  ('max_reasks', '2'),
  ('max_resubmissions', '2'),
  ('max_api_attempts', '3'),
  ('max_answer_retries', '1')
ON CONFLICT DO NOTHING;

INSERT INTO policy_documents (
  doc_id, version, title, effective_from, approval_status,
  legal_entity, audience, category, source_ref
) VALUES (
  'benefit_policy', 'v0.1', '시연 경조사비 규정', DATE '2026-12-01', 'approved',
  'policyflow_demo', 'employee', 'benefits', 'data/policies/benefit_policy.md'
)
ON CONFLICT DO NOTHING;

INSERT INTO policy_rules (
  benefit_type, policy_id, version, year_offset, amount, required_evidence
) VALUES
  ('parent_70', 'benefit_policy', 'v0.1', 70, 100000, '가족관계증명서'),
  ('child_first', 'benefit_policy', 'v0.1', 1, 100000, '가족관계증명서')
ON CONFLICT DO NOTHING;

INSERT INTO user_mapping (session_id, channel, demo_alias)
SELECT encode(hmac('bruno:' || alias, :'hmac_secret', 'sha256'), 'hex'), 'bruno', alias
FROM (VALUES ('demo-a'), ('demo-b')) AS actors(alias)
ON CONFLICT (demo_alias) DO NOTHING;

COMMIT;
