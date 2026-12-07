SET LOCAL search_path = policyflow, public;

CREATE OR REPLACE FUNCTION follow_claim(
  request_key uuid, session_key text, claim_key uuid, run_id text, observation jsonb DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow, public AS $$
DECLARE
  item claims%ROWTYPE;
  actor user_mapping%ROWTYPE;
  operation text;
  api_code integer;
  body jsonb;
  observed_event text;
  error_code text;
  had_event boolean;
  accepted_at timestamptz;
  pay_day date;
  pay_month date;
  business_date date;
  attempt integer;
  max_count integer;
  reply jsonb;
  retrying boolean := false;
BEGIN
  SELECT u.* INTO actor FROM user_mapping u JOIN incoming_events e USING (session_id)
    WHERE u.session_id=session_key AND u.enabled AND e.request_id=request_key;
  IF NOT FOUND THEN RETURN result_message('unauthorized','needs_info','요청을 확인할 수 없습니다.'); END IF;
  SELECT * INTO item FROM claims WHERE claim_id=claim_key AND session_id=session_key FOR UPDATE;
  IF NOT FOUND THEN RETURN result_message('not_found','needs_info','이 세션에서 확인할 수 있는 신청번호를 알려주세요.'); END IF;

  operation := CASE item.status WHEN 'waiting_evidence' THEN 'evidence' WHEN 'pending_hr' THEN 'decision'
    WHEN 'waiting_schedule' THEN 'schedule' END;
  IF operation IS NULL THEN RETURN claim_message(item); END IF;

  IF observation IS NOT NULL AND observation->>'operation'=operation THEN
    api_code := coalesce((observation->>'http_status')::integer,0);
    body := observation->'body';
    IF api_code NOT IN (200,409) OR body->'mock' IS DISTINCT FROM 'true'::jsonb THEN
      error_code := CASE WHEN api_code IN (200,409) THEN 'mock_response_required'
        WHEN api_code=0 THEN 'transport' ELSE 'http_'||api_code::text END;
      INSERT INTO claim_events(event_id,claim_id,request_id,execution_id,stage,result,error_code)
      VALUES ('api:'||request_key||':'||operation||':'||coalesce(observation->>'attempt','0'),
        item.claim_id,request_key,run_id,operation,'failed',error_code) ON CONFLICT DO NOTHING;
      PERFORM record_safe_failure(run_id,operation,error_code,coalesce((observation->>'duration_ms')::integer,0));
      retrying := coalesce(api_code=0 OR api_code=429 OR api_code BETWEEN 500 AND 599,false);
      IF NOT retrying THEN
        reply := claim_message(item);
        RETURN result_message(item.status,'needs_info',
          CASE WHEN operation='schedule' THEN reply->>'reply'
            ELSE '상태를 새로 확인하지 못했습니다. 인사팀에 문의해 주세요.' END,reply->'data');
      END IF;
    ELSIF operation='evidence' THEN
      IF body->'received' IS DISTINCT FROM 'true'::jsonb THEN RETURN claim_message(item); END IF;
      observed_event := body->>'event_id';
      IF coalesce(observed_event !~ '^[A-Za-z0-9._:-]{1,96}$',true) THEN
        RETURN result_message(item.status,'needs_info','모의 증빙 접수 기록을 확인해 주세요.');
      END IF;
      error_code := CASE WHEN body->>'claim_id' IS DISTINCT FROM item.claim_id::text THEN 'claim_mismatch'
        WHEN body->'attachment_ok' IS DISTINCT FROM 'true'::jsonb THEN 'attachment_missing' END;
      INSERT INTO claim_events(event_id,claim_id,request_id,execution_id,stage,result,error_code)
      VALUES ('evidence:'||observed_event,item.claim_id,request_key,run_id,operation,
        CASE WHEN error_code IS NULL THEN 'verified' ELSE 'held' END,error_code)
      ON CONFLICT DO NOTHING;
      had_event := NOT FOUND;
      IF error_code IS NOT NULL THEN
        IF error_code='attachment_missing' THEN
          IF NOT had_event THEN
            SELECT value::integer INTO STRICT max_count FROM settings WHERE name='max_resubmissions';
            INSERT INTO repeat_counters(scope_id,kind,attempts,max_attempts)
            VALUES(item.claim_id::text,'resubmit',1,max_count) ON CONFLICT (scope_id,kind)
            DO UPDATE SET attempts=repeat_counters.attempts+1,updated_at=now()
              WHERE repeat_counters.attempts<repeat_counters.max_attempts
            RETURNING attempts INTO attempt;
          ELSE
            SELECT attempts,max_attempts INTO attempt,max_count FROM repeat_counters
              WHERE scope_id=item.claim_id::text AND kind='resubmit';
          END IF;
          IF attempt IS NULL OR attempt>=max_count THEN
            RETURN result_message(item.status,'limit_reached','첨부를 확인하기 어렵습니다. 인사팀에 문의해 주세요.',claim_message(item)->'data');
          END IF;
          RETURN result_message(item.status,'needs_info','모의 이메일에 가족관계증명서를 첨부해 다시 제출해 주세요.',claim_message(item)->'data');
        END IF;
        RETURN result_message(item.status,'needs_info','모의 이메일에 기재한 신청번호를 확인해 주세요.',claim_message(item)->'data');
      END IF;
      IF had_event THEN RETURN claim_message(item); END IF;
      UPDATE claims SET status='pending_hr',evidence_status='verified',evidence_event_id=observed_event,
        evidence_ref='mock:'||observed_event,last_request_id=request_key,last_execution_id=run_id
        WHERE claim_id=item.claim_id AND status='waiting_evidence' RETURNING * INTO item;
    ELSIF operation='decision' THEN
      IF coalesce(body->>'decision','pending')='pending' THEN RETURN claim_message(item); END IF;
      observed_event := body->>'event_id';
      IF body->>'claim_id' IS DISTINCT FROM item.claim_id::text OR
          coalesce(observed_event !~ '^[A-Za-z0-9._:-]{1,96}$',true) OR
          coalesce(body->>'decision','') NOT IN ('approve','reject') THEN
        RETURN result_message(item.status,'needs_info','인사팀 결정 기록을 확인해 주세요.',claim_message(item)->'data');
      END IF;
      SELECT value::date INTO STRICT business_date FROM settings WHERE name='demo_business_date';
      PERFORM d.doc_id FROM policy_documents d JOIN policy_rules r ON r.policy_id=d.doc_id AND r.version=d.version
        WHERE d.doc_id=item.policy_id AND d.version=item.policy_version AND d.active AND d.approval_status='approved'
          AND d.legal_entity=actor.legal_entity AND d.audience=actor.audience
          AND business_date BETWEEN d.effective_from AND coalesce(d.effective_to,'infinity'::date)
          AND r.benefit_type=item.benefit_type AND r.amount=item.amount
        FOR SHARE OF d;
      IF NOT FOUND THEN RETURN result_message(item.status,'conflict','신청 당시 규정이 달라졌습니다. 인사팀에 문의해 주세요.',claim_message(item)->'data'); END IF;
      IF body->>'decision'='approve' THEN
        BEGIN
          IF coalesce(body->>'approved_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T.+(Z|[+-][0-9]{2}:[0-9]{2})$' THEN
            RETURN result_message(item.status,'needs_info','인사팀 승인 시각을 확인해 주세요.',claim_message(item)->'data');
          END IF;
          accepted_at := (body->>'approved_at')::timestamptz;
        EXCEPTION WHEN data_exception THEN
          RETURN result_message(item.status,'needs_info','인사팀 승인 시각을 확인해 주세요.',claim_message(item)->'data');
        END;
      ELSIF coalesce(body->>'reason_code','') NOT IN ('evidence_unverifiable','policy_not_met','review_rejected') THEN
        RETURN result_message(item.status,'needs_info','인사팀 반려 사유를 확인해 주세요.',claim_message(item)->'data');
      END IF;
      INSERT INTO claim_events(event_id,claim_id,request_id,execution_id,stage,result)
      VALUES ('decision:'||observed_event,item.claim_id,request_key,run_id,operation,body->>'decision') ON CONFLICT DO NOTHING;
      IF NOT FOUND THEN RETURN claim_message(item); END IF;
      UPDATE claims SET status=CASE WHEN body->>'decision'='approve' THEN 'waiting_schedule' ELSE 'rejected' END,
        decision=body->>'decision',decision_event_id=observed_event,approved_at=accepted_at,
        rejection_code=CASE WHEN body->>'decision'='reject' THEN body->>'reason_code' END,
        last_request_id=request_key,last_execution_id=run_id
      WHERE claim_id=item.claim_id AND status='pending_hr' RETURNING * INTO item;
    ELSE
      IF body->>'status' IS DISTINCT FROM 'scheduled' THEN RETURN claim_message(item); END IF;
      BEGIN
        pay_day := (body->>'pay_date')::date;
        pay_month := (date_trunc('month',item.approved_at AT TIME ZONE 'Asia/Seoul')+interval '1 month')::date;
        IF pay_day IS NULL OR date_trunc('month',pay_day)::date<>pay_month OR body->>'month' IS DISTINCT FROM to_char(pay_month,'YYYY-MM') THEN
          RETURN claim_message(item);
        END IF;
      EXCEPTION WHEN data_exception THEN RETURN claim_message(item);
      END;
      UPDATE claims SET status='payment_scheduled',scheduled_pay_date=pay_day,last_request_id=request_key,last_execution_id=run_id
        WHERE claim_id=item.claim_id AND status='waiting_schedule' RETURNING * INTO item;
    END IF;
  END IF;

  operation := CASE item.status WHEN 'waiting_evidence' THEN 'evidence' WHEN 'pending_hr' THEN 'decision'
    WHEN 'waiting_schedule' THEN 'schedule' END;
  IF operation IS NULL THEN RETURN claim_message(item); END IF;

  SELECT value::integer INTO STRICT max_count FROM settings WHERE name='max_api_attempts';
  INSERT INTO repeat_counters(scope_id,kind,attempts,max_attempts)
    VALUES (request_key::text||':'||operation,'api_retry',1,max_count)
  ON CONFLICT (scope_id,kind) DO UPDATE SET attempts=repeat_counters.attempts+1,updated_at=now()
    WHERE repeat_counters.attempts<repeat_counters.max_attempts
  RETURNING attempts INTO attempt;
  IF attempt IS NULL THEN
    reply := claim_message(item);
    RETURN result_message(item.status,'limit_reached',
      CASE WHEN item.status='waiting_schedule' THEN reply->>'reply'
        ELSE '현재 상태를 확인하기 어렵습니다. 인사팀에 문의해 주세요.' END,reply->'data');
  END IF;
  RETURN jsonb_build_object('route',CASE WHEN retrying THEN 'retry' ELSE 'fetch' END,
    'operation',operation,'attempt',attempt,'claim_id',item.claim_id,'request_id',request_key,
    'sessionId',session_key,'month',CASE WHEN operation='schedule' THEN
      to_char(date_trunc('month',item.approved_at AT TIME ZONE 'Asia/Seoul')+interval '1 month','YYYY-MM') END);
END;
$$;

CREATE OR REPLACE FUNCTION record_workflow_fault(run_id text, flow_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, policyflow, public AS $$
DECLARE
  request_key uuid;
BEGIN
  SELECT request_id INTO request_key FROM incoming_events
   WHERE execution_id=run_id ORDER BY received_at DESC LIMIT 1;
  INSERT INTO workflow_failures(execution_id,request_id,workflow_id,error_code)
  VALUES(run_id,request_key,flow_id,'workflow_error') ON CONFLICT DO NOTHING;
  IF request_key IS NOT NULL THEN
    UPDATE incoming_events SET ended_at=now(),end_reason='needs_info',
      result=result_message('unavailable','needs_info','요청을 처리하는 중 오류가 발생했습니다. 인사팀에 문의해 주세요.')
    WHERE request_id=request_key AND ended_at IS NULL;
  END IF;
  RETURN jsonb_build_object('execution_id',run_id,'request_id',request_key,'code','workflow_error');
END;
$$;
