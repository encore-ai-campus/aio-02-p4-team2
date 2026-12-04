<#
.SYNOPSIS
  PolicyFlow 로컬 환경을 한 번에 구성합니다 (Windows PowerShell).

.DESCRIPTION
  1. .env가 없으면 .env.example로 만들고 빈 비밀값을 무작위로 채웁니다.
  2. Docker 서비스(db, embedding-kure, n8n, mock-api)를 띄웁니다.
  3. .env 값으로 n8n 자격 증명을 만들고 WF-00~06을 노드 연결까지 마친 상태로 가져옵니다.
  4. 워크플로우를 게시하고 n8n을 재시작합니다.
  5. WF-05를 실행해 정책 문서를 KURE 벡터로 적재합니다.

.PARAMETER Yes
  이미 가져온 PolicyFlow 워크플로우가 있어도 묻지 않고 덮어씁니다.

.PARAMETER SkipIngest
  5단계(정책 적재)를 건너뜁니다.

.EXAMPLE
  ./scripts/Setup-PolicyFlow.ps1
#>
[CmdletBinding()]
param(
  [switch]$Yes,
  [switch]$SkipIngest
)

# 네이티브 명령의 stderr를 오류로 취급하지 않도록 Continue로 두고, 종료 코드로 판단합니다.
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = $utf8

function Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Compose { & docker compose @args; if ($LASTEXITCODE -ne 0) { throw "docker compose $($args -join ' ') 실패" } }
function N8n { & docker compose exec -T n8n @args; if ($LASTEXITCODE -ne 0) { throw "n8n 컨테이너 명령 실패: $($args -join ' ')" } }
function NewSecret {
  $bytes = New-Object byte[] 32
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  -join ($bytes | ForEach-Object { '{0:x2}' -f $_ })
}

# ---------------------------------------------------------------- 0. 사전 확인
Step 'Docker 확인'
& docker info | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Docker Desktop이 실행 중인지 확인하세요.' }

# ---------------------------------------------------------------- 1. .env
Step '.env 준비'
$envPath = Join-Path $root '.env'
if (-not (Test-Path $envPath)) {
  Copy-Item (Join-Path $root '.env.example') $envPath -ErrorAction Stop
  Write-Host '.env.example을 복사해 .env를 만들었습니다.'
}
$lines = [System.Collections.Generic.List[string]]([IO.File]::ReadAllLines($envPath, $utf8))

function Get-EnvValue($key) {
  foreach ($l in $lines) { if ($l -match "^\s*$([regex]::Escape($key))\s*=(.*)$") { return $Matches[1].Trim() } }
  return $null
}
function Set-EnvValue($key, $value) {
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") { $lines[$i] = "$key=$value"; return }
  }
  $lines.Add("$key=$value")
}

$generated = @()
$secretKeys = 'POSTGRES_PASSWORD', 'N8N_ENCRYPTION_KEY',
  'POLICYFLOW_INGRESS_PASSWORD', 'POLICYFLOW_APP_PASSWORD', 'POLICYFLOW_SEARCH_PASSWORD', 'POLICYFLOW_INGEST_PASSWORD',
  'POLICYFLOW_HMAC_SECRET', 'MOCK_API_KEY', 'MOCK_ADMIN_KEY', 'POLICYFLOW_WEBHOOK_KEY'
foreach ($k in $secretKeys) {
  if (-not (Get-EnvValue $k)) { Set-EnvValue $k (NewSecret); $generated += $k }
}
foreach ($k in 'OPENAI_API_KEY', 'TELEGRAM_BOT_TOKEN', 'REVIEWER_EMAIL') {
  if ($null -eq (Get-EnvValue $k)) { Set-EnvValue $k '' }
}
if (-not (Get-EnvValue 'OPENAI_API_KEY') -and -not $Yes) {
  $key = Read-Host 'OpenAI API 키를 입력하세요 (나중에 넣으려면 Enter)'
  if ($key) { Set-EnvValue 'OPENAI_API_KEY' $key.Trim() }
}
[IO.File]::WriteAllLines($envPath, $lines, $utf8)
if ($generated) { Write-Host "무작위 값으로 채움: $($generated -join ', ')" }

# ---------------------------------------------------------------- 2. Docker
Step 'Docker 서비스 시작 (첫 실행은 KURE 모델 다운로드로 몇 분 걸립니다)'
Compose up -d --build --wait

# ---------------------------------------------------------------- 3. 자격 증명·워크플로우
$existing = (& docker compose exec -T n8n n8n list:workflow) -join "`n"
if ($existing -match 'PolicyFlowBMain1' -and -not $Yes) {
  $answer = Read-Host '이미 PolicyFlow 워크플로우가 있습니다. 저장소 버전으로 덮어쓸까요? (y/N)'
  if ($answer -notmatch '^[yY]') { Write-Host '중단했습니다.'; exit 0 }
}

Step 'n8n 자격 증명과 워크플로우 가져오기'
try {
  & docker compose exec -T -u root n8n sh -c 'rm -rf /tmp/pf-setup && mkdir -p /tmp/pf-setup'
  Compose cp .env n8n:/tmp/pf-setup/.env
  Compose cp workspaces n8n:/tmp/pf-setup/workspaces
  Compose cp scripts/setup/build-n8n-import.cjs n8n:/tmp/pf-setup/build.cjs
  & docker compose exec -T -u root n8n chown -R node:node /tmp/pf-setup

  N8n node /tmp/pf-setup/build.cjs /tmp/pf-setup
  N8n n8n import:credentials --input=/tmp/pf-setup/out/credentials.json
  N8n n8n import:workflow --separate --input=/tmp/pf-setup/out/workflows
}
finally {
  & docker compose exec -T -u root n8n rm -rf /tmp/pf-setup
}

# ---------------------------------------------------------------- 4. 게시
Step '워크플로우 게시 후 n8n 재시작'
foreach ($id in 'PolicyFlowError1', 'PolicyFlowBRag01', 'PolicyFlowBApply', 'PolicyFlowBStatus', 'PolicyFlowMain01', 'PolicyFlowBMain1') {
  & docker compose exec -T n8n n8n publish:workflow --id=$id
  if ($LASTEXITCODE -ne 0) { Write-Warning "$id 게시 실패. n8n 화면에서 직접 게시하세요." }
}
Compose restart n8n
Compose up -d --wait n8n

# ---------------------------------------------------------------- 5. 정책 적재
if (-not $SkipIngest) {
  Step 'WF-05 정책 적재 (KURE 임베딩)'
  $out = (& docker compose exec -T -e N8N_RUNNERS_BROKER_PORT=5690 n8n n8n execute --id=PolicyRagIngest1) -join "`n"
  if ($LASTEXITCODE -ne 0) { Write-Warning "정책 적재 실패. n8n에서 WF-05를 열고 Execute workflow를 눌러 주세요.`n$out" }
  elseif ($out -match '"chunks":\s*(\d+)') { Write-Host "적재 완료: chunks $($Matches[1]) (기대값 52)" }
  else { Write-Host '적재 명령은 끝났습니다. n8n에서 WF-05 실행 기록의 "적재 합계"를 확인하세요.' }
}

# ---------------------------------------------------------------- 완료
$port = Get-EnvValue 'POLICYFLOW_N8N_PORT'; if (-not $port) { $port = '15678' }
Step '완료'
Write-Host "n8n 편집기: http://localhost:$port  (처음이면 owner 계정을 만드세요)"
Write-Host "Webhook 키(X-PolicyFlow-Key / Bruno webhookKey): .env의 POLICYFLOW_WEBHOOK_KEY"
if (-not (Get-EnvValue 'OPENAI_API_KEY')) { Write-Warning 'OPENAI_API_KEY가 비어 있습니다. .env에 넣고 스크립트를 다시 실행하거나 WF-01 모델 노드에 직접 연결하세요.' }
Write-Host 'Gmail(WF-04 승인 버튼 메일)은 n8n 화면에서 Gmail OAuth2로 직접 연결합니다.'
if (-not (Get-EnvValue 'TELEGRAM_BOT_TOKEN')) { Write-Host 'Telegram Trigger는 비활성 상태입니다. 봇을 쓰려면 TELEGRAM_BOT_TOKEN을 넣고 다시 실행하세요.' }
