# PolicyFlow

가온워크 직원용 복지 규정에 답변과 출처를 제공하고, 팀 시연에서 부모 칠순·자녀 첫돌 경조사비 신청을 처리합니다. 가온워크 규정은 `SME-01`의 `2027-01-01` 기준을 따릅니다. 신청 시연은 `policyflow_demo`의 `2026-12-01` 기준과 모의 증빙·승인·지급 일정을 사용합니다.

## Docker 준비

Docker Desktop에서 프로젝트의 `db`, `n8n`, `mock-api`, `embedding-kure`가 실행 중인지 확인합니다. 문서·질의 임베딩은 Docker 내부 KURE-v1을 사용합니다. 새 로컬 DB는 서비스 최초 시작 시 승인 규정과 신청 규칙을 초기화합니다. 기존 DB 볼륨을 사용하는 경우 [검색·적재 SQL](db/rag.sql), [업무 SQL](db/workflow.sql), 그리고 업무 SQL이 불러오는 [신청 상태 SQL](db/workflow-claims.sql)의 적용 상태를 확인합니다.

[n8n 편집기](http://127.0.0.1:15678/)의 기본 포트는 `15678`, 모의 API의 기본 포트는 `18000`입니다. 팀 로컬 설정에서 포트를 바꿨다면 각각 `POLICYFLOW_N8N_PORT`, `POLICYFLOW_MOCK_PORT`를 따릅니다.

## Bruno 사용을 위한 VS Code 준비

VS Code에서 이 저장소를 열면 `bruno` 폴더에서 요청 본문과 검증 조건을 확인할 수 있습니다. Bruno에서는 그 폴더를 컬렉션으로 열고 **Local** 환경을 선택합니다. 로컬 포트 연결 방식은 [Bruno 연결 안내](bruno/README.md)에 있습니다.

## n8n 연결

1. n8n에서 새 워크플로우를 열고 메뉴의 **Import from File**로 아래 파일을 각각 가져옵니다.

| 순서 | n8n에 가져올 파일 | 용도 |
| --- | --- | --- |
| 1 | [WF-06_오류_기록.json](workspaces/WF-06_오류_기록.json) | 자동 실행 오류 기록 |
| 2 | [WF-02_규정_검색_답변.json](workspaces/WF-02_규정_검색_답변.json) | 승인 규정 검색과 시연 조항 조회 |
| 3 | [WF-03_자격_신청.json](workspaces/WF-03_자격_신청.json) | 자격·지급액 판정 및 신청 기록 |
| 4 | [WF-04_증빙_승인_일정.json](workspaces/WF-04_증빙_승인_일정.json) | 모의 증빙, 인사팀 결정, 지급 일정 |
| 5 | [WF-05_정책_적재.json](workspaces/WF-05_정책_적재.json) | 정책 파일 수동 적재 |
| 6 | [WF-01_메인_분기.json](workspaces/WF-01_메인_분기.json) | 문의 분류, 업무 분기, 답변 생성과 검증 |
| 7 | [WF-00_복지_챗봇.json](workspaces/WF-00_복지_챗봇.json) | Telegram·Webhook 수신과 채널 회신 |

2. 각 노드를 열고 아래 연결을 선택합니다. PostgreSQL의 호스트는 `db`, 포트는 `5432`, 데이터베이스는 `policyflow`입니다. 역할 암호와 HMAC 값은 팀 로컬 설정에서 확인합니다.

| 워크플로우 | 노드 | n8n Credentials 연결 |
| --- | --- | --- |
| WF-02 | `승인 규정 검색`, `시연 승인 조항 조회` | PostgreSQL `policyflow_search` |
| WF-01 | `분류 모델`, `근거로 답변 생성`, `답변 모델`, `검증 모델` | 팀의 기존 OpenAI Credential |
| WF-06 | `업무 오류 기록` | PostgreSQL `policyflow_app` |
| WF-03 | `규칙 판정과 신청 기록` | PostgreSQL `policyflow_app` |
| WF-04 | `상태 검증과 다음 단계` | PostgreSQL `policyflow_app` |
| WF-04 | `모의 API 조회` | Header Auth 이름 `X-API-Key`, 값 `MOCK_API_KEY` |
| WF-05 | `정책 저장과 활성화` | PostgreSQL `policyflow_ingest` |
| WF-00 | `사용자와 이벤트 확인`, `회신 결과 저장` | PostgreSQL `policyflow_ingress` |
| WF-00 | `세션 HMAC` | Crypto Credential의 **HMAC Secret**에 `POLICYFLOW_HMAC_SECRET` |
| WF-00 | `Telegram Trigger`, `Telegram 회신` | 같은 Telegram 봇 Credential |
| WF-00 | `시연 Webhook`, `기존 규정 Webhook` | 같은 Header Auth를 선택합니다. 헤더 이름은 `X-PolicyFlow-Key`이고, 값을 Bruno `Local`의 비밀 변수 `webhookKey`에 연결합니다. |

3. 호출 노드에서 가져온 워크플로우를 선택합니다. WF-00의 `WF-01 메인 호출`은 **WF-01**, WF-01의 `WF-02 규정 검색`은 **WF-02**, `신청 판정 호출`은 **WF-03**, `상태 확인 호출`은 **WF-04**에 연결합니다. WF-03의 `필수 근거 조회`도 **WF-02**에 연결합니다. WF-00~05의 Settings에서 Error workflow로 **WF-06 오류 기록**을 선택한 뒤 WF-06, WF-02~05, WF-01 순서로 게시합니다.
4. WF-05에서 **Execute workflow**를 눌러 KURE 벡터를 적재합니다. 마지막 `적재 합계`에서 `count: 14`와 `chunks: 52`를 확인합니다. 가온워크가 12문서·47청크이고 팀 시연이 2문서·5청크입니다. WF-00을 게시하고 `policyflow-rag`와 `policyflow-test` 두 Webhook의 **Production URL**을 확인합니다. 기존 Q&A 워크플로우가 `policyflow-rag`를 사용 중이면 전환할 때 그 게시를 먼저 해제합니다.

## Telegram 시연

Telegram에서 **@policyflow_p4_test_bot**과 개인 대화를 열고 `부모 칠순 지급 기준을 알려주세요.`를 보냅니다. 답변과 시연 규정 출처를 확인합니다. 시연 사용자는 Telegram 사용자 ID를 HMAC 처리한 세션으로 등록되어 있어야 합니다.

Telegram 수신은 ngrok 무료 고정 도메인을 사용합니다. `.env`에 `NGROK_AUTHTOKEN`과 `N8N_WEBHOOK_URL=https://<계정의 ngrok-free.dev 도메인>/`을 넣고 `docker compose --profile tunnel up -d --wait`로 띄운 뒤 WF-00을 다시 게시합니다. 주소는 재시작해도 바뀌지 않습니다. `ngrok/traffic-policy.yml`이 Telegram 트리거 경로만 통과시키므로 편집기와 다른 웹훅은 외부에서 404입니다. 로컬 n8n 편집기는 기존 주소를 사용합니다.

웹훅 연결이 풀렸을 때의 확인과 재등록 순서는 [Telegram 웹훅 재등록](docs/handoff/Telegram_웹훅_재등록.md)을 참고합니다.

## Bruno 시연

### 규정 답변

`POST /webhook/policyflow-rag`에 `X-PolicyFlow-Key`와 JSON 본문을 보냅니다. 기본 데이터에서 아래 질문은 HTTP 200, `ok`, 가온워크 경조금 지원 `v1.0-sim 제2조`를 반환하며, 부모 출생연도 `+70`과 `100,000원`을 안내합니다.

```json
{"chatInput":"부모 칠순 지급 기준을 알려주세요."}
```

컬렉션의 **근거 부족** 요청은 HTTP 200, `no_evidence`, 빈 `evidence`와 인사팀 안내를 확인합니다. **규정 답변과 출처** 요청은 자녀 첫돌 경조사비의 지급 금액과 신청 대상 연도를 묻고 HTTP 200, `ok`, 승인 규정 인용을 확인합니다.

### 경조사비 신청

`POST /webhook/policyflow-test`에 같은 Webhook 헤더와 아래 합성 본문을 보냅니다. `waiting_evidence`와 함께 2026년 대상, `100,000원`, `data.claim_id`가 반환됩니다. 다른 시연을 시작할 때는 새 `event_id`를 사용합니다.

```json
{"actor":"demo-a","event_id":"demo-parent-apply-01","chatInput":"부모 칠순 신청할게요.","birth_date":"1956-07-02"}
```

모의 API에 아래 순서로 시연 결과를 등록합니다. 기본 주소는 `http://127.0.0.1:18000`이고, 등록 요청에는 `X-Admin-Key` 값 `MOCK_ADMIN_KEY`와 단계별로 고유한 `Idempotency-Key`를 넣습니다. `claim_id`는 신청 응답에서 받은 값을 사용합니다.

| 순서 | 등록 요청 | JSON 필드 |
| --- | --- | --- |
| 1 | `POST /admin/evidence` | `claim_id`, `attachment_ok: true` |
| 2 | 같은 `actor`와 `claim_id`로 챗봇 상태 조회 | 새 `event_id`, `chatInput: "신청 상태 알려주세요."`. `pending_hr`를 확인합니다. |
| 3 | `POST /admin/decisions` | `claim_id`, `decision: "approve"`, `approved_at: "2026-12-02T09:15:00+09:00"` |
| 4 | `POST /admin/calendar` | `month: "2027-01"`, `pay_date: "2027-01-15"` |
| 5 | 같은 `actor`와 `claim_id`로 챗봇 상태 재조회 | 새 `event_id`로 `payment_scheduled`와 모의 예정일 `2027-01-15`를 확인합니다. |

## 요청과 서브 워크플로우 계약

| 연결 | 입력 | 반환 |
| --- | --- | --- |
| 표준 Webhook → WF-00 | 필수 문자열 `actor`, `event_id`, `chatInput`. 선택 문자열 `birth_date`, `claim_id` | `status`, `end_reason`, `reply`, `message`, 객체 `data`, 배열 `evidence` |
| WF-01 → WF-02 가온워크 | `mode: "gaonwork"`, `body.chatInput`에 개인정보 검사된 질문 | `mode: "gaonwork_bundle"`, 검색 입력 `request`, 승인 범위 검색 결과 `lookup`, 오류 확인용 `transport` |
| WF-01·WF-03 → WF-02 시연 근거 | `mode: "demo"`, `purpose`, 선택 `benefit_type`, 서버의 `as_of`, `legal_entity`, `audience`. 신청 자격 근거는 `purpose: "criteria"`, `benefit_type: "parent_70"` 또는 `"child_first"` | 같은 검색 계약. 현재 시연의 승인 문서 또는 일치하지 않는 버전 상태 |
| WF-01 → WF-03 | `request_id`, `sessionId`, 시연 범위 및 문의 유형. 판정 가능하면 `birth_year`, 보완 중이면 `pending_benefit_type` 등 같은 세션 문맥 | 자격과 금액 또는 보완·보류 안내. 적격 시 `data.claim_id` 포함 |
| WF-01 → WF-04 | `request_id`, `sessionId`와 조회할 `claim_id` 또는 같은 세션의 `recent_claim_id` | 현재 상태, 모의 증빙·결정 결과, 승인 후 확인된 `scheduled_pay_date` |

워크플로우 실행 기록은 성공·실패·수동 실행과 진행 단계를 저장합니다. 업무 오류 테이블에는 실행 ID·단계·오류 코드·소요 시간을 기록합니다. 시연과 테스트는 합성 입력을 사용합니다.

## 문서

[문서 목차](docs/README.md) · [가온워크 통합 설계](docs/workflows/가온워크_통합_설계.md) · [실행 검증](docs/workflows/가온워크_실행_검증.md) · [이전 업무 시연](legacy/README.md)
