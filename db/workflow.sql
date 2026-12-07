BEGIN;
SET LOCAL ROLE policyflow_owner;
SET LOCAL search_path = policyflow, public;

ALTER TABLE incoming_events ADD COLUMN IF NOT EXISTS execution_id text;
ALTER TABLE incoming_events ADD COLUMN IF NOT EXISTS result jsonb;
ALTER TABLE conversations ADD COLUMN IF NOT EXISTS pending_birth_year integer CHECK (pending_birth_year BETWEEN 1000 AND 9999);
ALTER TABLE claims ADD COLUMN IF NOT EXISTS created_request_id uuid REFERENCES incoming_events(request_id);
CREATE UNIQUE INDEX IF NOT EXISTS one_claim_per_request ON claims (created_request_id)
  WHERE created_request_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS workflow_failures (
  execution_id text PRIMARY KEY,
  request_id uuid REFERENCES incoming_events(request_id),
  workflow_id text NOT NULL,
  error_code text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE workflow_failures ALTER COLUMN workflow_id DROP NOT NULL;
ALTER TABLE workflow_failures ADD COLUMN IF NOT EXISTS step text;
ALTER TABLE workflow_failures ADD COLUMN IF NOT EXISTS duration_ms integer CHECK (duration_ms >= 0);

CREATE OR REPLACE FUNCTION record_safe_failure(run_id text, failure_step text, failure_code text, elapsed_ms integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow, public AS $$
BEGIN
  IF run_id IS NULL OR run_id !~ '^[A-Za-z0-9_-]{1,64}$'
     OR failure_step IS NULL OR failure_step NOT IN ('ingress','workflow','evidence','decision','schedule')
     OR failure_code IS NULL OR failure_code !~ '^[a-z0-9_]{1,64}$'
     OR elapsed_ms IS NULL OR elapsed_ms < 0 THEN
    RETURN false;
  END IF;
  INSERT INTO workflow_failures(execution_id,step,error_code,duration_ms)
  VALUES(run_id,failure_step,failure_code,elapsed_ms) ON CONFLICT DO NOTHING;
  RETURN FOUND;
END;
$$;

CREATE OR REPLACE FUNCTION result_message(code text, reason text, reply_text text, fields jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_build_object('status',code,'end_reason',reason,'reply',reply_text,
    'message',reply_text,'data',fields,'evidence','[]'::jsonb);
$$;

CREATE OR REPLACE FUNCTION begin_request(event_key text, session_key text, run_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow, public AS $$
DECLARE
  actor user_mapping%ROWTYPE;
  request incoming_events%ROWTYPE;
  recent conversations%ROWTYPE;
  inserted boolean;
BEGIN
  SELECT * INTO actor FROM user_mapping WHERE session_id=session_key AND enabled;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('route','reply','result', result_message('unauthorized','needs_info','등록된 시연 사용자만 이용할 수 있습니다.'));
  END IF;
  INSERT INTO incoming_events (event_id,session_id,execution_id)
  VALUES (event_key,session_key,run_id) ON CONFLICT DO NOTHING RETURNING * INTO request;
  inserted := FOUND;
  IF NOT inserted THEN
    SELECT * INTO request FROM incoming_events WHERE event_id=event_key;
    IF request.session_id IS DISTINCT FROM session_key THEN
      RETURN jsonb_build_object('route','reply','result',result_message('unauthorized','needs_info','요청을 확인할 수 없습니다.'));
    END IF;
    IF request.ended_at IS NOT NULL THEN
      RETURN jsonb_build_object('route','reply','result',coalesce(request.result,
        result_message('duplicate','completed','이미 접수된 요청입니다.')));
    END IF;
    RETURN jsonb_build_object('route','reply','result',result_message('in_progress','completed','같은 요청을 처리 중입니다.'));
  END IF;
  SELECT * INTO recent FROM conversations WHERE session_id=session_key AND expires_at > now();
  RETURN jsonb_build_object('route','run','context',jsonb_build_object(
    'sessionId',actor.session_id,'request_id',request.request_id,'event_id',request.event_id,'legal_entity',actor.legal_entity,
    'audience',actor.audience,'as_of',(SELECT value FROM settings WHERE name='demo_business_date'),
    'pending_intent',recent.intent,'pending_benefit_type',recent.benefit_type,'recent_claim_id',recent.claim_id,'pending_birth_year',recent.pending_birth_year
  ));
END;
$$;

CREATE OR REPLACE FUNCTION finish_request(request_key uuid, session_key text, response jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow, public AS $$
DECLARE saved jsonb;
BEGIN
  IF response->>'end_reason' IS NULL OR response->>'end_reason' NOT IN ('completed','needs_info','conflict','limit_reached')
      OR jsonb_typeof(response->'reply') IS DISTINCT FROM 'string' OR length(response->>'reply') > 1600 THEN
    response := result_message('unavailable','needs_info','지금은 요청을 처리하기 어렵습니다. 인사팀에 문의해 주세요.');
  END IF;
  UPDATE incoming_events SET ended_at=now(),end_reason=response->>'end_reason',result=response
    WHERE request_id=request_key AND session_id=session_key AND ended_at IS NULL
    RETURNING result INTO saved;
  IF NOT FOUND THEN
    SELECT result INTO saved FROM incoming_events WHERE request_id=request_key AND session_id=session_key;
  END IF;
  RETURN coalesce(saved,result_message('unavailable','needs_info','요청 결과를 확인할 수 없습니다.'));
END;
$$;

CREATE OR REPLACE FUNCTION claim_message(item claims)
RETURNS jsonb LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, policyflow, public AS $$
DECLARE
  fields jsonb := jsonb_strip_nulls(jsonb_build_object(
    'claim_id', CASE WHEN item.status NOT IN ('checking','ineligible') THEN item.claim_id END,
    'claim_status', item.status, 'eligible_year', item.eligible_year,
    'amount', CASE WHEN item.status NOT IN ('checking','ineligible') THEN item.amount END,
    'approved_at', CASE WHEN item.decision = 'approve' AND item.approved_at IS NOT NULL
      THEN to_char(item.approved_at AT TIME ZONE 'Asia/Seoul', 'YYYY-MM-DD') END,
    'scheduled_pay_date', item.scheduled_pay_date
  ));
  benefit_name text := CASE item.benefit_type WHEN 'parent_70' THEN '부모 칠순' WHEN 'child_first' THEN '자녀 첫돌' ELSE '경조사' END;
  body text;
BEGIN
  body := CASE item.status
    WHEN 'checking' THEN '경조사비 신청 자격을 확인 중입니다.'
    WHEN 'ineligible' THEN CASE WHEN item.eligible_year < extract(year FROM (SELECT value::date FROM settings WHERE name='demo_business_date'))
      THEN format('대상 연도는 %s년입니다. 신청 기간이 지났습니다.',item.eligible_year)
      ELSE format('대상 연도는 %s년입니다. 해당 연도에 신청할 수 있습니다.',item.eligible_year) END
    WHEN 'waiting_evidence' THEN format(
      E'%s 경조사비의 대상 연도는 %s년이며 신청 가능합니다.\n\n지급 금액: %s원\n신청번호: %s\n현재 상태: 증빙 제출 대기\n\n가족관계증명서를 모의 이메일로 제출하고 신청번호를 함께 기재해 주세요. 인사팀 승인 후 지급 예정일을 안내합니다.\n\n이 신청은 시연용 모의 처리입니다.',
      benefit_name,item.eligible_year,to_char(item.amount,'FM999,999,990'),item.claim_id)
    WHEN 'pending_hr' THEN E'신청번호와 첨부 검사 결과를 확인했습니다. 가족관계증명서가 모의 접수되었습니다.\n\n현재 상태: 인사팀 검토 대기\n인사팀 승인 후 지급 일정을 확인할 수 있습니다.'
    WHEN 'rejected' THEN '인사팀이 신청을 반려했습니다. ' || CASE item.rejection_code
      WHEN 'evidence_unverifiable' THEN '모의 증빙을 확인할 수 없습니다.'
      WHEN 'policy_not_met' THEN '시연용 지급 규정에 맞지 않습니다.'
      ELSE '자세한 사유는 인사팀에서 확인해 주세요.' END
    WHEN 'waiting_schedule' THEN '인사팀이 신청을 승인했습니다. 지급 일정을 확인 중입니다.'
    WHEN 'payment_scheduled' THEN format(
      E'%s 경조사비 신청이 모의 인사팀 승인되었습니다.\n\n신청번호: %s\n지급 금액: %s원\n승인일: %s\n모의 지급 예정일: %s\n현재 상태: 지급 예정\n\n승인 다음 달 경비 집행일 기준으로 안내드립니다. 실제 지급이 아닌 시연용 모의 처리입니다.',
      benefit_name,item.claim_id,to_char(item.amount,'FM999,999,990'),
      coalesce(to_char(item.approved_at AT TIME ZONE 'Asia/Seoul','YYYY-MM-DD'),'확인 중'),item.scheduled_pay_date)
  END;
  RETURN result_message(item.status,'completed',body,fields);
END;
$$;
CREATE OR REPLACE FUNCTION apply_benefit(
  request_key uuid, session_key text, run_id text, category text, birth_year integer,
  lookup_status text, lookup_version text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow, public AS $$
DECLARE
  actor user_mapping%ROWTYPE;
  rule policy_rules%ROWTYPE;
  item claims%ROWTYPE;
  business_date date;
  target_year integer;
  attempts_made integer;
  max_questions integer;
  had_context boolean;
  prompt_text text;
BEGIN
  SELECT u.* INTO actor FROM user_mapping u JOIN incoming_events e USING (session_id)
    WHERE u.session_id=session_key AND u.enabled AND e.request_id=request_key
    FOR UPDATE OF u;
  IF NOT FOUND THEN RETURN result_message('unauthorized','needs_info','요청을 확인할 수 없습니다.'); END IF;

  SELECT * INTO item FROM claims WHERE created_request_id=request_key;
  IF FOUND THEN RETURN claim_message(item); END IF;

  IF category IS NULL OR category NOT IN ('parent_70','child_first') OR
      birth_year IS NULL OR birth_year NOT BETWEEN 1000 AND 9999 THEN
    SELECT EXISTS(SELECT FROM conversations WHERE session_id=session_key AND intent='apply' AND expires_at>now()) INTO had_context;
    IF NOT had_context THEN
      DELETE FROM repeat_counters WHERE scope_id='application:'||session_key AND kind='reask';
    END IF;
    SELECT value::integer INTO STRICT max_questions FROM settings WHERE name='max_reasks';
    INSERT INTO repeat_counters(scope_id,kind,attempts,max_attempts) VALUES ('application:'||session_key,'reask',1,max_questions)
    ON CONFLICT (scope_id,kind) DO UPDATE SET attempts=repeat_counters.attempts+1,updated_at=now()
       WHERE repeat_counters.attempts<repeat_counters.max_attempts
    RETURNING attempts INTO attempts_made;
    IF attempts_made IS NULL THEN
      RETURN result_message('checking','limit_reached','입력 내용을 확인하기 어렵습니다. 인사팀에 문의해 주세요.');
    END IF;
    INSERT INTO conversations(session_id,intent,benefit_type,pending_birth_year,expires_at)
    VALUES (session_key,'apply',CASE WHEN category IN ('parent_70','child_first') THEN category END,
      CASE WHEN birth_year BETWEEN 1000 AND 9999 THEN birth_year END,now()+interval '7 days')
    ON CONFLICT (session_id) DO UPDATE SET intent=excluded.intent,benefit_type=excluded.benefit_type,
      pending_birth_year=excluded.pending_birth_year,expires_at=excluded.expires_at;
    prompt_text := CASE WHEN category IS NULL OR category NOT IN ('parent_70','child_first')
      THEN '부모 칠순과 자녀 첫돌 중 신청하실 유형을 알려주세요.'
      ELSE '생년월일을 YYYY-MM-DD 형식으로 알려주세요.' END;
    RETURN result_message('checking','needs_info',prompt_text);
  END IF;

  IF lookup_status IS DISTINCT FROM 'ok' OR lookup_version IS NULL THEN
    RETURN result_message('checking',CASE WHEN lookup_status='conflict' THEN 'conflict' ELSE 'needs_info' END,
      '신청 기준이 되는 규정을 확인하지 못했습니다. 인사팀에 문의해 주세요.');
  END IF;
  SELECT value::date INTO STRICT business_date FROM settings WHERE name='demo_business_date';
  SELECT r.* INTO rule FROM policy_rules r JOIN policy_documents d
    ON d.doc_id=r.policy_id AND d.version=r.version
    WHERE r.benefit_type=apply_benefit.category AND r.version=lookup_version AND r.policy_id='benefit_policy'
      AND d.active AND d.approval_status='approved' AND d.legal_entity=actor.legal_entity AND d.audience=actor.audience
      AND business_date BETWEEN d.effective_from AND coalesce(d.effective_to,'infinity'::date)
    FOR SHARE OF d;
  IF NOT FOUND THEN
    RETURN result_message('checking','conflict','업무 규칙과 승인 규정의 버전이 다릅니다. 인사팀에 문의해 주세요.');
  END IF;

  target_year := birth_year + rule.year_offset;
  INSERT INTO claims(session_id,benefit_type,eligible_year,amount,policy_id,policy_version,last_request_id,last_execution_id,created_request_id)
    VALUES (session_key,category,target_year,rule.amount,rule.policy_id,rule.version,request_key,run_id,request_key)
    RETURNING * INTO item;
  UPDATE claims SET status=CASE WHEN target_year=extract(year FROM business_date) THEN 'waiting_evidence' ELSE 'ineligible' END
    WHERE claim_id=item.claim_id RETURNING * INTO item;
  INSERT INTO conversations(session_id,claim_id,expires_at) VALUES(session_key,CASE WHEN item.status='waiting_evidence' THEN item.claim_id END,now()+interval '7 days')
    ON CONFLICT (session_id) DO UPDATE SET intent=NULL,benefit_type=NULL,pending_birth_year=NULL,claim_id=coalesce(excluded.claim_id,conversations.claim_id),expires_at=excluded.expires_at;
  DELETE FROM repeat_counters WHERE scope_id='application:'||session_key AND kind='reask';
  RETURN claim_message(item);
END;
$$;

\i /policyflow-db/workflow-claims.sql
REVOKE ALL ON FUNCTION record_safe_failure(text,text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION record_safe_failure(text,text,text,integer) TO policyflow_ingress;

REVOKE ALL ON FUNCTION begin_request(text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION finish_request(uuid,text,jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION apply_benefit(uuid,text,text,text,integer,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION follow_claim(uuid,text,uuid,text,jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION record_workflow_fault(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION begin_request(text,text,text) TO policyflow_ingress;
GRANT EXECUTE ON FUNCTION finish_request(uuid,text,jsonb) TO policyflow_ingress;
GRANT EXECUTE ON FUNCTION apply_benefit(uuid,text,text,text,integer,text,text) TO policyflow_app;
GRANT EXECUTE ON FUNCTION follow_claim(uuid,text,uuid,text,jsonb) TO policyflow_app;
GRANT EXECUTE ON FUNCTION record_workflow_fault(text,text) TO policyflow_app;
COMMIT;
