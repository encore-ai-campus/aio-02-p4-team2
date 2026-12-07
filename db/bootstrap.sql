\set ON_ERROR_STOP on
\set ingress_password ''
\set app_password ''
\set search_password ''
\set ingest_password ''
\set hmac_secret ''
\getenv ingress_password POLICYFLOW_INGRESS_PASSWORD
\getenv app_password POLICYFLOW_APP_PASSWORD
\getenv search_password POLICYFLOW_SEARCH_PASSWORD
\getenv ingest_password POLICYFLOW_INGEST_PASSWORD
\getenv hmac_secret POLICYFLOW_HMAC_SECRET

SELECT '' NOT IN (:'ingress_password', :'app_password', :'search_password', :'ingest_password')
       AND length(:'hmac_secret') >= 32 AS config_ready \gset
\if :config_ready
\else
DO $$
BEGIN
  RAISE EXCEPTION 'Set the four POLICYFLOW database passwords and a POLICYFLOW_HMAC_SECRET of at least 32 characters';
END;
$$;
\endif

SELECT pg_advisory_lock(4612301);

SELECT format('CREATE ROLE %I NOLOGIN', role_name)
FROM (VALUES
  ('policyflow_owner'), ('policyflow_ingress'), ('policyflow_app'),
  ('policyflow_search'), ('policyflow_ingest')
) AS roles(role_name)
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = role_name) \gexec

SELECT format('ALTER ROLE %I LOGIN PASSWORD %L', role_name, role_password)
FROM (VALUES
  ('policyflow_ingress', :'ingress_password'), ('policyflow_app', :'app_password'),
  ('policyflow_search', :'search_password'), ('policyflow_ingest', :'ingest_password')
) AS credentials(role_name, role_password) \gexec

SELECT 'CREATE DATABASE policyflow OWNER policyflow_owner'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'policyflow') \gexec

REVOKE CONNECT, TEMPORARY ON DATABASE policyflow FROM PUBLIC;
GRANT CONNECT ON DATABASE policyflow TO policyflow_ingress, policyflow_app, policyflow_search, policyflow_ingest;
ALTER ROLE policyflow_ingress IN DATABASE policyflow SET search_path = policyflow, public;
ALTER ROLE policyflow_app IN DATABASE policyflow SET search_path = policyflow, public;
ALTER ROLE policyflow_search IN DATABASE policyflow SET search_path = policyflow, policyflow_vectors, public;
ALTER ROLE policyflow_ingest IN DATABASE policyflow SET search_path = policyflow_vectors, policyflow, public;

\connect policyflow
\i /policyflow-db/schema.sql
\i /policyflow-db/seed.sql
\i /policyflow-db/rag.sql
\i /policyflow-db/workflow.sql
