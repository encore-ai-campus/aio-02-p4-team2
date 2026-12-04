# policyflow-n8n

PolicyFlow는 n8n, PostgreSQL/pgvector, 모의 API로 사내 복지 챗봇을 시연합니다. [PRD](../docs/drafts/PRD.md) · [워크플로우 구조](../docs/workflows/01b_구조_결정.md) · [파일 인수인계와 실제 연결](../docs/handoff/06_파일_정리.md)

## 로컬 준비

프로젝트 루트에서 PowerShell을 엽니다. Docker Desktop을 실행한 뒤 명령을 찾습니다.

```powershell
$policyflowDocker = (Get-Command docker -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1).Source
if (-not $policyflowDocker) {
    $policyflowDocker = Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop\resources\bin\docker.exe'
}
if (-not (Test-Path -LiteralPath $policyflowDocker)) {
    $policyflowDocker = Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin\docker.exe'
}
& $policyflowDocker version
& $policyflowDocker compose version
```

`.env`가 없을 때 `.env.example`을 복사하고 빈 비밀값을 채웁니다. 비밀번호와 키는 각각 다른 값을 사용합니다. 기존 볼륨의 PostgreSQL 계정과 n8n 암호화 키는 현재 값을 사용합니다. Telegram과 OpenAI의 키는 n8n Credentials에 입력합니다.

```powershell
if (-not (Test-Path -LiteralPath .env)) { Copy-Item -LiteralPath .env.example -Destination .env }
```

| 환경 변수 | 역할 |
| --- | --- |
| `POSTGRES_USER`, `POSTGRES_PASSWORD` | n8n 내부 DB와 초기화에 쓰는 DB 계정 |
| `N8N_ENCRYPTION_KEY` | n8n 자격 증명 암호화 키 |
| `TIMEZONE`, `N8N_WEBHOOK_URL` | 시간대와 웹훅 공개 주소 |
| `POLICYFLOW_DB_PORT`, `POLICYFLOW_N8N_PORT`, `POLICYFLOW_MOCK_PORT` | 이 PC에서 연결하는 포트 |
| `POLICYFLOW_INGRESS_PASSWORD`, `POLICYFLOW_APP_PASSWORD` | 사용자 조회와 업무 처리 DB 계정의 비밀번호 |
| `POLICYFLOW_SEARCH_PASSWORD`, `POLICYFLOW_INGEST_PASSWORD` | 정책 검색과 적재 DB 계정의 비밀번호 |
| `POLICYFLOW_HMAC_SECRET` | 32자 이상의 시연 사용자 키 변환용 비밀값 |
| `MOCK_API_KEY`, `MOCK_ADMIN_KEY` | 모의 API 조회 및 시험 자료 등록 키 |

Docker 서비스는 `127.0.0.1`에 제공합니다. 기본 호스트 포트는 PostgreSQL `15432`, n8n `15678`, 모의 API `18000`입니다. Compose는 `POLICYFLOW_N8N_PORT=15678`에서 `N8N_EDITOR_BASE_URL=http://localhost:15678`을 구성합니다. Compose 내부에서는 `db:5432`, `n8n:5678`, `mock-api:8000`을 사용합니다.

## 새 볼륨과 기존 볼륨

**처음 실행하는 경우** DB가 초기화 스크립트를 실행합니다.

```powershell
& $policyflowDocker compose config --quiet
& $policyflowDocker compose up -d --wait
& $policyflowDocker compose ps
```

**이미 PolicyFlow의 `db_data`가 있는 경우** DB만 먼저 올리고 업무 DB 초기화를 한 번 실행합니다.

```powershell
& $policyflowDocker compose up -d --wait db
& $policyflowDocker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d n8n -f /policyflow-db/bootstrap.sql'
& $policyflowDocker compose up -d --wait
```

기본 주소의 n8n 편집기에 접속하고 모의 API 준비 상태를 확인합니다. 호스트 포트를 바꿨다면 같은 값으로 접속합니다. [n8n 편집기](http://localhost:15678) · [모의 API 준비 상태](http://127.0.0.1:18000/health)

```powershell
Invoke-RestMethod 'http://127.0.0.1:18000/health'
& $policyflowDocker compose exec -T db sh -c 'psql -X -U "$POSTGRES_USER" -d policyflow -c "SELECT count(*) FROM policyflow.policy_rules"'
```

정책 파일은 `data/policies`에 둡니다. n8n에서 `/data/policies`로 읽습니다. 최초 DB 초기화에는 RAG SQL이 포함됩니다. 기존 `policyflow` DB에는 아래 명령을 적용하고 n8n 설정을 갱신합니다. [RAG 적재·검색 설정](../docs/workflows/03_RAG.md)

```powershell
& $policyflowDocker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d policyflow -f /policyflow-db/rag.sql'
& $policyflowDocker compose up -d --wait n8n
```

## 시연 자격 증명과 Telegram

n8n의 PostgreSQL 자격 증명은 호스트 `db`, 포트 `5432`, 데이터베이스 `policyflow`에 연결합니다. 사용자별 비밀번호는 [업무 DB 초기화 안내](../docs/workflows/02_환경과_데이터.md#2-업무-db-초기화)를 따릅니다. 모의 API의 읽기 키는 n8n의 Header Auth 자격 증명에 `X-API-Key`로 설정합니다.

WF-00의 `Crypto` v2는 `Hmac Secret` 자격 증명을 사용합니다. DB 초기화의 `POLICYFLOW_HMAC_SECRET`과 같은 값을 n8n 자격 증명에 입력합니다. `N8N_BLOCK_ENV_ACCESS_IN_NODE=true`를 적용하며 워크플로우에는 자격 증명 참조만 붙습니다. SQL 초기화는 `demo-a`와 `demo-b`의 테스트 세션 두 개를 등록합니다. Telegram 시험 사용자를 등록할 때는 Git에 포함되지 않는 `.local/telegram-user.sql`에 `\set telegram_user_id`와 해당 시험 ID를 한 줄로 적고 다음 줄에 `\i /policyflow-db/register_telegram.sql`을 넣습니다.

```powershell
Get-Content -LiteralPath .local/telegram-user.sql |
    & $policyflowDocker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d policyflow -f -'
```

ngrok은 `ngrok http 15678 --url <고정-도메인> --inspect=false`로 연결합니다. 발급된 HTTPS 주소를 `.env`의 `N8N_WEBHOOK_URL`에 넣고 `& $policyflowDocker compose up -d --wait n8n`으로 n8n을 다시 띄웁니다. 편집기는 `http://localhost:15678`에서 엽니다. 편집기에서 Telegram을 테스트한 뒤 WF-00을 다시 게시해 봇이 운영 주소로 받는지 확인합니다. [n8n 웹훅 주소 설정](https://docs.n8n.io/hosting/configuration/configuration-examples/webhook-url/) · [Telegram 웹훅 테스트](https://docs.n8n.io/integrations/builtin/trigger-nodes/n8n-nodes-base.telegramtrigger/common-issues/)

## 워크플로우 불러오기

처음 실행하는 DB나 위의 `bootstrap.sql`을 적용한 DB에는 WF-00·03·04·06의 업무 함수가 포함됩니다. 기존 업무 DB에 이번 변경분만 반영할 때는 아래 명령을 사용합니다.

```powershell
& $policyflowDocker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d policyflow -f /policyflow-db/workflow.sql'
```

1. n8n의 같은 프로젝트에 `legacy/workspaces/WF-00_*.json`부터 `WF-06_*.json`까지 7개를 가져옵니다.
2. WF-00의 시연 Webhook에 헤더 이름 `X-PolicyFlow-Key`로 Header Auth 자격 증명을 연결합니다. Telegram 트리거와 회신 노드에는 같은 기본 Telegram 자격 증명을 연결합니다.
3. 각 Postgres 노드에 업무 역할별 자격 증명을 붙이고, WF-01·02·05의 OpenAI 노드에 OpenAI 자격 증명을 연결합니다. WF-04는 `X-API-Key`로 모의 API를 읽습니다.
4. Execute Sub-workflow의 대상과 Error Workflow 설정을 가져온 워크플로우로 연결합니다. WF-05를 수동 실행해 정책을 활성화한 뒤 WF-06 → WF-02 → WF-03·04 → WF-01 → WF-00 순서로 게시합니다.
5. 시연 헤더와 `actor`·`event_id`·`chatInput`이 있는 JSON을 `POST http://localhost:15678/webhook/policyflow-test`로 보내 신규 요청과 회신을 확인합니다.

[노드별 연결·자격 증명](../docs/handoff/06_파일_정리.md) · [시연 요청 예시](../docs/workflows/04_워크플로우_상세.md) · [Bruno 테스트 재현](../docs/workflows/05_테스트와_점검.md)

## 워크플로우 내보내기

워크플로우가 만들어지면 n8n에서 해당 ID를 확인하고 Git에 포함되지 않는 임시 폴더로 내보냅니다.

```powershell
$workflowId = Read-Host '내보낼 워크플로우 ID'
New-Item -ItemType Directory -Path .local/exports -Force | Out-Null
& $policyflowDocker compose exec -T n8n n8n export:workflow "--id=$workflowId" --output=/tmp/policyflow-export.json
& $policyflowDocker compose cp n8n:/tmp/policyflow-export.json .local/exports/raw.json
```

공유용 사본 `.local/exports/reviewed.json`에서 `credentials`와 `pinData`를 제거하고, Code와 메모의 값까지 확인한 뒤 PowerShell 7에서 검사합니다. 이전 업무 시연의 임포트 JSON은 `legacy/workspaces`에 있습니다.

```powershell
& .\scripts\Test-WorkflowExport.ps1 -Path .local/exports/reviewed.json
```

## 상태 확인과 중지

```powershell
& $policyflowDocker compose ps
& $policyflowDocker compose logs --tail 80 n8n
& $policyflowDocker compose down
```
