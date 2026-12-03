# PolicyFlow RAG MVP

가온워크 직원용 복지 규정 12종에서 답과 출처를 확인합니다. 시연 법인은 SME-01, 기준일은 2027-01-01입니다. 기존 팀 규정 두 종은 policyflow_demo 법인에서 별도로 보존합니다. [정책 출처와 차이](docs/RAG_가온워크_규정_시연.md) · [검증 결과](docs/가온워크_실행_검증.md)

 워크플로우는 질문·답변과 수동 문서 적재 두 개입니다. 기존 워크플로우와 요청 예시는 legacy 폴더에 보관합니다.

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

`.env`가 없을 때 `.env.example`을 복사하고 빈 비밀값을 채웁니다. 비밀번호와 키는 각각 다른 값을 사용합니다. 기존 볼륨의 PostgreSQL 계정과 n8n 암호화 키는 현재 값을 사용합니다. OpenAI 키는 n8n Credentials에 입력합니다.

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

Docker 서비스는 `127.0.0.1`에 제공합니다. KURE는 Compose 내부에서만 접근합니다. 최초 실행은 CPU 패키지와 고정 모델 다운로드를 포함합니다. 재실행은 모델 캐시 볼륨을 사용합니다. 기본 호스트 포트는 PostgreSQL `15432`, n8n `15678`, 모의 API `18000`입니다. Compose는 `POLICYFLOW_N8N_PORT=15678`에서 `N8N_EDITOR_BASE_URL=http://localhost:15678`을 구성합니다. Compose 내부에서는 `db:5432`, `n8n:5678`, `mock-api:8000`을 사용합니다.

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

## n8n 연결

1. n8n 편집기(http://localhost:15678)에서 workspaces의 JSON 두 개를 가져옵니다. 이전 질문 워크플로우를 유지하려면 새 워크플로우를 만들고 파일을 가져옵니다.
2. 질문 Webhook에 Header Auth를 연결합니다. 헤더 이름은 `X-PolicyFlow-Key`입니다. 두 임베딩 노드는 Compose의 KURE를 인증 없이 호출합니다. 답변 생성 노드에만 n8n OpenAI 자격 증명을 연결합니다.
3. PostgreSQL 자격 증명의 호스트는 `db`, 포트는 `5432`, DB는 `policyflow`입니다. 검색 노드에는 `policyflow_search`, 적재 노드에는 `policyflow_ingest` 계정을 지정합니다.
4. 정책 적재를 수동 실행하고 결과를 확인한 뒤 질문 워크플로우를 게시합니다. 정상 적재 시 SME-01 문서 12종(47청크)과 별도 팀 문서 2종(5청크)이 표시됩니다. 기존 DB에는 초기화 SQL을 다시 적용한 뒤 수동 적재합니다.

## 팀원 테스트

루트에서 `./scripts/Start-PolicyFlowBruno.ps1`을 실행해 Bruno를 열고 Local의 `webhookKey`에 Header Auth 값을 입력합니다.

| 시나리오 | 기대 결과 |
| --- | --- |
| 정상 답변 | 첫돌 지원금 질문에 HTTP 200, `ok`, 답변 및 조항 출처 |
| 근거 부족 | 저장된 규정과 관련 없는 질문에 HTTP 200, `no_evidence`, 빈 출처 |
| DB 연결 실패 | 테스트용 복사본의 검색 노드에 연결이 실패하는 임시 DB 자격 증명을 지정하고 실행. HTTP 503, `policy_search_failed`와 검색 노드의 오류 출력 확인 |

테스트용 복사본은 Webhook 경로를 변경하고 그 경로에 요청합니다. OpenAI 호출 실패는 HTTP 502로 반환합니다. 질문은 가상 데이터로 테스트합니다.

| 연결 | 전달하는 값 |
| --- | --- |
| Webhook → 검색 입력 검사 | 필수 문자열 `chatInput`. 예시 `{"chatInput":"자녀 첫돌 지원금은 얼마야?"}` |
| 벡터 검사 → 규정 검색 | 정규화한 1536차원 벡터와 고정 기준일·법인·열람 범위 |
| 규정 검색 → 답변 생성 | 질문과 검색된 조항 본문·인용 번호 |
| 답변 정리 → HTTP 응답 | `status`, `code`, `reply`, `evidence`. 성공 시 출처에 제목·버전·조항·원문 참조 포함 |

로컬 포트는 루트 `.env`의 `POLICYFLOW_N8N_PORT`로 정합니다. 예를 들어 16543을 설정하고 Compose 서비스를 다시 만들면 편집기와 웹훅을 같은 16543에서 사용합니다. 외부 프록시용으로 명시한 공개 URL은 우선합니다. [Bruno 실행 방법](bruno/README.md)

검색은 사번이나 개인 상태를 조회하지 않습니다. 모호한 요청에는 `clarify`, 직접 근거가 없으면 `no_evidence`와 빈 출처를 반환합니다. 준비된 Docker에서 WF-05로 수동 적재하고 WF-00을 게시한 뒤 직원 질문을 보냅니다. [구현·평가 설계](docs/가온워크_통합_설계.md)
