\set ON_ERROR_STOP on
\getenv hmac_secret POLICYFLOW_HMAC_SECRET

BEGIN;
SET LOCAL ROLE policyflow_owner;
SET LOCAL search_path = policyflow, public;

INSERT INTO user_mapping (session_id, channel, telegram_user_id)
VALUES (
  encode(hmac((:'telegram_user_id'::bigint)::text, :'hmac_secret', 'sha256'), 'hex'),
  'telegram',
  :'telegram_user_id'::bigint
)
ON CONFLICT (telegram_user_id) DO NOTHING;

COMMIT;
