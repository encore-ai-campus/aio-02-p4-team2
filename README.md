![PolicyFlow: 규정 질문에서 RAG 검색·근거 답변, n8n 신청·승인 흐름까지](docs/assets/policyflow-overview.png)

# PolicyFlow — n8n 기반 복지 규정 안내 및 신청 자동화

## 프로젝트 개요

가상 기업 가온워크의 복지 규정을 활용한 시연 프로젝트입니다. 직원의 규정 질문에 답변과 출처를 제공하고, 팀 시연에서 부모 칠순·자녀 첫돌 경조사비 신청을 처리합니다. 가온워크 규정은 `SME-01`의 `2027-01-01` 기준을 따릅니다. 신청 시연은 `policyflow_demo`의 `2026-12-01` 기준과 모의 증빙·승인·지급 일정을 사용합니다. 규정 자료는 가상 시연용이며 실제 회사의 승인 규정이나 지급 근거가 아닙니다.

## 팀원 소개

| 이름 | 역할 |
| --- | --- |
| 이홍진 | 팀장 · 기획 · 설계 |
| 신영석 | RAG 적재 · 검색 |
| 성관현 | n8n 워크플로우 구현 |
| 조권식 | 검증 · 테스트 |

## 프로젝트 산출물

### [노코드 워크플로우 설계서](docs/drafts/노코드_워크플로우_설계서.md)

- n8n WF-00~06으로 Telegram·Webhook 수신, 문의 분류, 규정 답변과 신청 처리를 구성합니다.
- LLM은 문의 분류와 답변 생성·검증을 맡고, 규칙 노드와 DB는 자격·금액·상태 전이를 처리합니다.
- 부모 칠순·자녀 첫돌 신청은 모의 증빙 접수와 인사팀 메일 승인 후 상태 조회로 지급 일정을 확인합니다.

<<<<<<< Updated upstream
1. [빠른 시작: 셋업 스크립트](#1-빠른-시작-셋업-스크립트) ← 처음이면 여기부터
2. [수동 설치 (스크립트를 쓰지 않을 때)](#2-수동-설치-스크립트를-쓰지-않을-때)
3. [Telegram 시연](#3-telegram-시연)
4. [Bruno 시연](#4-bruno-시연)
5. [요청과 서브 워크플로우 계약](#5-요청과-서브-워크플로우-계약)
6. [참고 문서](#6-참고-문서)

---

## 1. 빠른 시작: 셋업 스크립트

새 PC에서 아래 스크립트 한 번으로 Docker 서비스, n8n 자격 증명, WF-00~06 가져오기·연결·게시, 정책 적재까지 끝납니다. [2. 수동 설치](#2-수동-설치-스크립트를-쓰지-않을-때)는 스크립트를 쓰지 않을 때만 필요합니다.

### 1.1 실행

저장소를 내려받은 뒤 Docker와 Docker Compose를 설치하고 Docker 서비스를 실행합니다. 아래 명령은 저장소 루트에서 실행합니다. Windows에서는 Docker Desktop의 Linux 컨테이너 환경을 사용합니다.

| 단계 | Windows (PowerShell) | macOS·Linux |
| --- | --- | --- |
| 실행 | `powershell -ExecutionPolicy Bypass -File scripts\Setup-PolicyFlow.ps1` | `bash scripts/setup-policyflow.sh` |
| 다시 실행(묻지 않고 덮어쓰기) | `... -Yes` | `... --yes` |
| 정책 적재 생략 | `... -SkipIngest` | `... --skip-ingest` |

### 1.2 스크립트가 하는 일


1. `.env`가 없으면 `.env.example`로 만들고, 비어 있는 DB 암호·암호화 키·HMAC·모의 API 키·`POLICYFLOW_WEBHOOK_KEY`를 무작위 값으로 채웁니다. 이미 값이 있으면 그대로 둡니다. OpenAI 키를 물어보며 Enter로 건너뛸 수 있습니다.
2. `docker compose up -d --build --wait`로 `db`, `embedding-kure`, `n8n`, `mock-api`를 띄웁니다. 첫 실행은 KURE 모델 다운로드로 몇 분 걸립니다.
3. [build-n8n-import.cjs](scripts/setup/build-n8n-import.cjs)가 `.env` 값으로 PostgreSQL 역할 4개, Header Auth 3개, HMAC Crypto 자격 증명을 만들고 각 노드에 연결한 뒤 n8n CLI로 가져옵니다. 워크플로우 ID가 고정돼 있어 서브 워크플로우 호출과 Error workflow도 자동으로 연결됩니다.
4. WF-06, WF-02~04, WF-01, WF-00 순서로 게시하고 n8n을 재시작합니다.
5. WF-05를 실행해 KURE 벡터를 적재하고 `chunks` 값(기대값 52)을 출력합니다.

비밀값이 든 임시 파일은 n8n 컨테이너 안에서만 만들고 실행 후 지웁니다. `.env`는 Git에 올리지 않습니다.

### 1.3 스크립트 실행 후 직접 할 일

| 항목 | 방법 |
| --- | --- |
| n8n owner 계정 | [n8n 편집기](http://127.0.0.1:15678/)에 처음 접속해 만듭니다. |
| OpenAI | `.env`의 `OPENAI_API_KEY`에 넣고 스크립트를 다시 실행하면 WF-01 모델 노드에 연결됩니다. |
| Gmail | WF-04 `승인 버튼 메일`에서 Gmail OAuth2 Credential을 만들고 로그인합니다. 검토자 주소는 `.env`의 `REVIEWER_EMAIL`에 넣으면 스크립트가 `reviewer@example.com`을 바꿉니다. |
| Telegram | `TELEGRAM_BOT_TOKEN`이 비어 있으면 `Telegram Trigger`를 비활성화한 채 게시합니다. 봇 하나에는 웹훅 주소가 하나뿐이므로 팀원은 각자 봇을 만들어 토큰을 넣습니다. 공개 주소는 아래 [Telegram 시연](#3-telegram-시연)의 ngrok 설정을 따릅니다. |
| Bruno | 비밀 변수 `webhookKey`에 `.env`의 `POLICYFLOW_WEBHOOK_KEY` 값을 넣습니다. |

스크립트를 다시 실행하면 저장소의 `workspaces` JSON으로 n8n 워크플로우를 덮어씁니다. n8n 화면에서 고친 내용이 있으면 먼저 JSON으로 내보내 저장소에 반영합니다.

---

## 2. 수동 설치 (스크립트를 쓰지 않을 때)

셋업 스크립트를 실행했다면 이 장은 건너뛰고 [3. Telegram 시연](#3-telegram-시연)으로 갑니다.

### 2.1 Docker 준비

Docker와 Docker Compose를 준비하고 Docker 서비스를 실행합니다. 저장소 루트에 `.env`가 없다면 아래 명령으로 만듭니다. 기존 `.env`가 있으면 복사하지 않고 해당 파일을 수정합니다.

| Windows (PowerShell) | macOS·Linux |
| --- | --- |
| `Copy-Item .env.example .env` | `cp .env.example .env` |

`.env`에서 아래 값을 채웁니다. 비밀값은 비밀번호 생성기 등으로 각각 별도로 생성한 충분히 긴 무작위 값을 사용합니다. `POLICYFLOW_HMAC_SECRET`은 최소 32자여야 합니다.

| 설정 | 용도 |
| --- | --- |
| `POSTGRES_PASSWORD` | PostgreSQL 관리자 계정 암호 |
| `POLICYFLOW_INGRESS_PASSWORD`, `POLICYFLOW_APP_PASSWORD`, `POLICYFLOW_SEARCH_PASSWORD`, `POLICYFLOW_INGEST_PASSWORD` | n8n에서 사용할 역할별 DB 암호 |
| `N8N_ENCRYPTION_KEY` | n8n 자격 증명 암호화 키 |
| `POLICYFLOW_HMAC_SECRET` | 사용자 세션 식별용 HMAC 키 |
| `MOCK_API_KEY`, `MOCK_ADMIN_KEY` | 모의 API 조회·등록 키 |
| `POLICYFLOW_WEBHOOK_KEY` | Webhook과 승인 요청에 공통으로 사용할 Header Auth 값 |

수동 설치에서는 아래 [n8n 연결](#23-n8n-연결)에 따라 자격 증명을 직접 만듭니다. `.env`에 `OPENAI_API_KEY`, `TELEGRAM_BOT_TOKEN`, `REVIEWER_EMAIL`을 넣는 것만으로는 워크플로우에 연결되지 않습니다. 자동 연결은 셋업 스크립트가 수행합니다.

```sh
docker compose up -d --build --wait
docker compose ps
```

`db`, `n8n`, `mock-api`, `embedding-kure`가 정상 실행되는지 확인한 뒤 n8n 편집기에서 owner 계정을 만듭니다. 문서·질의 임베딩은 Docker 내부 KURE-v1을 사용합니다. 새 로컬 DB는 서비스 최초 시작 시 승인 규정과 신청 규칙을 초기화합니다. 기존 DB 볼륨을 사용하는 경우 [검색·적재 SQL](db/rag.sql), [업무 SQL](db/workflow.sql), 그리고 업무 SQL이 불러오는 [신청 상태 SQL](db/workflow-claims.sql)의 적용 상태를 확인합니다. 기존 볼륨에서는 `.env`의 DB 암호나 HMAC 키를 바꿔도 DB 계정과 등록된 세션이 자동 갱신되지 않습니다.

[n8n 편집기](http://127.0.0.1:15678/)의 기본 포트는 `15678`, 모의 API의 기본 포트는 `18000`입니다. 팀 로컬 설정에서 포트를 바꿨다면 각각 `POLICYFLOW_N8N_PORT`, `POLICYFLOW_MOCK_PORT`를 따릅니다.

### 2.2 Bruno 사용을 위한 VS Code 준비

VS Code에서 이 저장소를 열면 `bruno` 폴더에서 요청 본문과 검증 조건을 확인할 수 있습니다. Bruno에서는 그 폴더를 컬렉션으로 열고 **Local** 환경을 선택합니다. 로컬 포트 연결 방식은 [Bruno 연결 안내](bruno/README.md)에 있습니다.

### 2.3 n8n 연결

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
| WF-04 | `승인 버튼 메일` | 시연 발신 Gmail의 Gmail OAuth2 Credential. n8n은 `http://localhost:15678`로 열어 연결합니다. |
| WF-03·WF-04 | `증빙 자동 접수`, `모의 결정 등록` | Header Auth 이름 `X-Admin-Key`, 값 `MOCK_ADMIN_KEY` |
| WF-03·WF-04 | `승인 요청 시작`, `승인 요청 수신` | 같은 Header Auth를 선택합니다. 헤더 이름은 `X-PolicyFlow-Key`입니다. |
| WF-05 | `정책 저장과 활성화` | PostgreSQL `policyflow_ingest` |
| WF-00 | `사용자와 이벤트 확인`, `회신 결과 저장` | PostgreSQL `policyflow_ingress` |
| WF-00 | `세션 HMAC` | Crypto Credential의 **HMAC Secret**에 `POLICYFLOW_HMAC_SECRET` |
| WF-00 | `Telegram Trigger`, `Telegram 회신` | 같은 Telegram 봇 Credential |
| WF-00 | `시연 Webhook`, `기존 규정 Webhook` | 같은 Header Auth를 선택합니다. 헤더 이름은 `X-PolicyFlow-Key`이고, 값을 Bruno `Local`의 비밀 변수 `webhookKey`에 연결합니다. |

3. 호출 노드에서 가져온 워크플로우를 선택합니다. WF-00의 `WF-01 메인 호출`은 **WF-01**, WF-01의 `WF-02 규정 검색`은 **WF-02**, `신청 판정 호출`은 **WF-03**, `상태 확인 호출`은 **WF-04**에 연결합니다. WF-03의 `필수 근거 조회`도 **WF-02**에 연결합니다. WF-00~05의 Settings에서 Error workflow로 **WF-06 오류 기록**을 선택한 뒤 WF-06, WF-02~05, WF-01 순서로 게시합니다.
   WF-04 `승인 버튼 메일`의 `reviewer@example.com`을 시연 검토자 주소로 바꿉니다. 실제 주소는 n8n에만 두고 저장소 JSON에는 넣지 않습니다. WF-04를 게시하면 인사팀이 메일의 승인·반려 버튼을 눌러 결과를 등록할 수 있습니다.
4. WF-05에서 **Execute workflow**를 눌러 KURE 벡터를 적재합니다. 마지막 `적재 합계`에서 `count: 14`와 `chunks: 52`를 확인합니다. 가온워크가 12문서·47청크이고 팀 시연이 2문서·5청크입니다. WF-00을 게시하고 `policyflow-rag`와 `policyflow-test` 두 Webhook의 **Production URL**을 확인합니다. 기존 Q&A 워크플로우가 `policyflow-rag`를 사용 중이면 전환할 때 그 게시를 먼저 해제합니다.

---

## 3. Telegram 시연

본인이 설정한 토큰의 Telegram 봇을 사용합니다. **@policyflow_p4_test_bot**은 팀 공용 시연 봇이며, 개인 환경에서 만든 봇과 구분합니다.

Telegram 수신은 ngrok 무료 고정 도메인을 사용합니다. `.env`에 `NGROK_AUTHTOKEN`과 `N8N_WEBHOOK_URL=https://<계정의 ngrok-free.dev 도메인>/`을 넣고 `docker compose --profile tunnel up -d --wait`로 띄운 뒤 WF-00을 다시 게시합니다. 주소는 재시작해도 바뀌지 않습니다. `ngrok/traffic-policy.yml`이 Telegram 트리거와 서명된 메일 승인 버튼 경로만 통과시키므로 편집기와 다른 웹훅은 외부에서 404입니다. 로컬 n8n 편집기는 기존 주소를 사용합니다.

시연 전에 대화할 사용자의 숫자형 Telegram 사용자 ID를 [사용자 등록 SQL](db/register_telegram.sql)로 등록합니다. 봇 ID나 `@사용자명`이 아니라, 해당 사용자가 보낸 메시지의 `message.from.id`를 사용합니다. 아래 `123456789`를 실제 사용자 ID로 바꾸고 저장소 루트에서 실행합니다. `POSTGRES_USER`를 기본값에서 변경했다면 `-U n8n`도 해당 계정으로 바꿉니다.

```sh
docker compose exec -T db psql -U n8n -d policyflow -v telegram_user_id=123456789 -f /policyflow-db/register_telegram.sql
```

SQL은 DB 컨테이너의 `POLICYFLOW_HMAC_SECRET`으로 세션을 생성합니다. WF-00의 `세션 HMAC` 자격 증명에도 같은 값을 사용해야 합니다. 미등록 사용자는 이용이 차단됩니다. 등록 후 해당 봇과 **개인 대화**를 열고 `부모 칠순 지급 기준을 알려주세요.`를 보내 답변과 시연 규정 출처를 확인합니다.

---

## 4. Bruno 시연

### 4.1 규정 답변

`POST /webhook/policyflow-rag`에 `X-PolicyFlow-Key`와 JSON 본문을 보냅니다. 기본 데이터에서 아래 질문은 HTTP 200, `ok`, 가온워크 경조금 지원 `v1.0-sim 제2조`를 반환하며, 부모 출생연도 `+70`과 `100,000원`을 안내합니다.

```json
{"chatInput":"부모 칠순 지급 기준을 알려주세요."}
=======
```mermaid
flowchart LR
    A[Telegram / Webhook] --> B[문의 분류]
    B --> C[규정 검색·답변 검증]
    C --> D[채널 회신]
    B --> E[자격 판정·신청]
    E --> D
    E --> F[모의 증빙·메일 승인]
    B --> G[상태 조회·지급 일정 확인]
    F -. 승인 결과 .-> G
    G --> D
>>>>>>> Stashed changes
```

### [RAG 아키텍처 설계서](docs/drafts/RAG_아키텍처_설계서.md)

- 승인된 Markdown 규정을 조항 단위로 나누고, KURE-v1으로 임베딩해 PostgreSQL·pgvector에 저장합니다.
- 개인정보를 제외한 질의를 임베딩하고, 승인 상태·시행일 등 적용 범위를 제한해 관련 근거를 검색합니다.
- 인용과 답변 근거를 검증해 문서명·버전·조항을 함께 안내하며, 근거 부족이나 충돌은 인사팀 확인으로 연결합니다.

```mermaid
flowchart LR
    A[승인 규정] --> B[조항 청킹·KURE 임베딩]
    B --> C[(PostgreSQL / pgvector)]
    D[비식별 질의] --> E[질의 임베딩·범위 필터 검색]
    C --> E
    E --> F[답변 생성·근거 검증]
    F --> G[출처 포함 답변 / 확인 안내]
```

### [워크플로우 실행 결과서](docs/drafts/워크플로우_실행_결과서.md)

- V24의 저장된 질문·최종 응답 1,000건을 전수 재검토해 성공 638건, 실패 362건, 성공률 63.8%로 판정했습니다.
- 답변 내용은 953건 중 596건 성공(62.5%), 기능 검증은 47건 중 43건 성공(91.5%)이며 불필요한 거절과 핵심 내용 누락이 주요 개선 대상입니다.
- 동일 응답의 재평가 결과로, 신규 실행에 따른 개선 효과나 전체 운영 합격을 의미하지 않습니다.

## 실제 시연 화면

부모 칠순 경조사비 신청부터 인사팀 메일 승인, 지급 예정일 조회까지 진행한 화면입니다. 증빙·승인·지급은 시연용 모의 처리입니다.

<<<<<<< Updated upstream
Bruno에서 `POST http://127.0.0.1:18000/admin/calendar` 요청을 만들고 아래 헤더와 JSON 본문을 설정합니다. 포트를 변경했다면 `POLICYFLOW_MOCK_PORT` 값을 사용합니다.

| 헤더 | 값 |
| --- | --- |
| `Content-Type` | `application/json` |
| `X-Admin-Key` | `.env`의 `MOCK_ADMIN_KEY`를 Bruno 비밀 변수로 설정해 참조 |
| `Idempotency-Key` | 예: `demo-calendar-2027-01-01` (새 등록마다 고유한 값) |

```json
{"month":"2027-01","pay_date":"2027-01-25"}
```

`month`는 **실제 승인 시각(`approved_at`)을 한국 시간으로 환산한 달의 다음 달**입니다. 위 본문은 2026년 12월에 승인한 경우의 예시이며, 고정 시연 기준일만으로 지급 월을 정하지 않습니다. `month`는 `YYYY-MM`, `pay_date`는 같은 달의 유효한 `YYYY-MM-DD` 날짜여야 합니다. 등록 후 새 `event_id`로 신청 상태를 다시 조회해 지급 예정일을 확인합니다.

---
=======
### Telegram 신청 및 상태 조회
>>>>>>> Stashed changes

신청 접수 후 증빙 확인과 인사팀 검토를 거쳐, 승인된 신청의 지급 예정일을 확인합니다.

<img src="docs/assets/demo-telegram-claim.png" alt="Telegram에서 부모 칠순 경조사비를 신청하고 검토 대기 및 승인 후 지급 예정일을 조회한 화면" width="600">

### Gmail 승인 요청

인사팀 담당자가 신청번호·금액·모의 증빙 접수 내용을 확인하고 승인 또는 반려합니다.

<img src="docs/assets/demo-gmail-approval.png" alt="경조사비 신청의 금액과 모의 증빙 접수 내용, 승인·반려 버튼이 표시된 Gmail 승인 요청 화면" width="600">

## 기술 스택

| 구분 | 기술 | 역할 |
| --- | --- | --- |
<<<<<<< Updated upstream
| 규정 Webhook `/webhook/policyflow-rag` → WF-00 | 필수 문자열 `chatInput` | `status`, `code`, `reply`, 배열 `evidence` |
| 시연 Webhook `/webhook/policyflow-test` → WF-00 | 필수 문자열 `actor`, `event_id`, `chatInput`. 선택 문자열 `birth_date`, `claim_id` | `status`, `end_reason`, `reply`, `message`, 객체 `data`, 배열 `evidence` |
| WF-01 → WF-02 가온워크 | `mode: "gaonwork"`, `body.chatInput`에 개인정보 검사된 질문 | `mode: "gaonwork_bundle"`, 검색 입력 `request`, 승인 범위 검색 결과 `lookup`, 오류 확인용 `transport` |
| WF-01·WF-03 → WF-02 시연 근거 | `mode: "demo"`, `purpose`, 선택 `benefit_type`, 서버의 `as_of`, `legal_entity`, `audience`. 신청 자격 근거는 `purpose: "criteria"`, `benefit_type: "parent_70"` 또는 `"child_first"` | `status`, `responseStatus`, `code`, `httpStatus`, `policy_version`, `reply`, 배열 `evidence`. `status`는 `ok`, `no_evidence`, `conflict`, `unavailable` 중 하나 |
| WF-01 → WF-03 | `request_id`, `sessionId`, 시연 범위 및 문의 유형. 판정 가능하면 `birth_year`, 보완 중이면 `pending_benefit_type` 등 같은 세션 문맥 | 자격과 금액 또는 보완·보류 안내. 적격 시 `data.claim_id` 포함 |
| WF-01 → WF-04 | `request_id`, `sessionId`와 조회할 `claim_id` 또는 같은 세션의 `recent_claim_id` | 현재 상태, 모의 증빙·결정 결과, 승인 후 확인된 `scheduled_pay_date` |

두 Webhook 모두 `X-PolicyFlow-Key` 헤더가 필요합니다. `chatInput`은 공백만으로 구성할 수 없으며, 앞뒤 공백을 제거하기 전 기준으로 최대 450자입니다. 규정 Webhook에는 생년월일·연락처 등 개인정보를 넣지 않습니다.

시연 Webhook의 `actor`는 영문·숫자·밑줄·하이픈으로 된 1~64자이며 등록된 시연 사용자여야 합니다. 초기 데이터에는 `demo-a`, `demo-b`가 있습니다. `event_id`는 영문·숫자·마침표·밑줄·하이픈으로 된 1~64자입니다. 새 요청에는 새 값을 쓰고 동일 요청의 재전송에는 같은 값을 사용합니다. `birth_date`는 예시처럼 `YYYY-MM-DD` 형식의 유효한 날짜를, `claim_id`는 신청 응답에서 받은 UUID를 전달합니다.

워크플로우 실행 기록은 성공·실패·수동 실행과 진행 단계를 저장합니다. 업무 오류 테이블에는 실행 ID·단계·오류 코드·소요 시간을 기록합니다. 시연과 테스트는 합성 입력을 사용합니다.
=======
| 워크플로우 | n8n | 문의 분류·업무 분기, 신청·승인 연동, 실행·오류 기록 |
| 답변 모델 | OpenAI `gpt-6-luna` | 문의 분류, 근거 기반 답변 생성·검증 |
| 임베딩 | KURE-v1, Sentence Transformers, PyTorch | 정책 문서와 질의의 벡터 변환 |
| 데이터 저장 | PostgreSQL, pgvector | 정책·벡터 검색, 사용자 세션과 신청 상태 관리 |
| 처리 로직 | JavaScript, SQL, Python | n8n 노드 로직, 업무 규칙, 임베딩·모의 API 서버 |
| 채널·승인 | Telegram Bot API, Gmail OAuth2 | 챗봇 대화와 메일 승인·반려 |
| 실행 환경 | Docker Compose, ngrok | 로컬 서비스 구성과 공개 HTTPS 콜백 |
| API 점검 | Bruno | Webhook 요청·응답 및 서비스 연결 확인 |

## 세팅 및 실행
>>>>>>> Stashed changes

[세팅 및 시연 안내](docs/SETUP.md)에서 자동·수동 설치, 자격 증명 연결, 정책 적재, Telegram·Bruno 시연과 요청 계약을 확인하세요.

## 참고 문서

[문서 목록](docs/README.md) · [가온워크 통합 설계](docs/workflows/가온워크_통합_설계.md) · [실행 검증](docs/workflows/가온워크_실행_검증.md) · [이전 업무 시연](legacy/README.md)
