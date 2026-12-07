#!/usr/bin/env bash
# PolicyFlow 로컬 환경을 한 번에 구성합니다 (macOS / Linux).
# Setup-PolicyFlow.ps1과 같은 순서로 동작합니다.
#   ./scripts/setup-policyflow.sh [--yes] [--skip-ingest]
set -euo pipefail

YES=0; SKIP_INGEST=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) YES=1 ;;
    --skip-ingest) SKIP_INGEST=1 ;;
    *) echo "알 수 없는 옵션: $arg" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."
step() { printf '\n==> %s\n' "$1"; }
secret() { head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
n8n_exec() { docker compose exec -T n8n "$@"; }

step 'Docker 확인'
docker info >/dev/null 2>&1 || { echo 'Docker가 실행 중인지 확인하세요.' >&2; exit 1; }

step '.env 준비'
[ -f .env ] || { cp .env.example .env; echo '.env.example을 복사해 .env를 만들었습니다.'; }
get_env() { sed -n "s/^[[:space:]]*$1[[:space:]]*=\(.*\)$/\1/p" .env | tail -n1 | tr -d '\r' | sed 's/[[:space:]]*$//'; }
has_env() { grep -qE "^[[:space:]]*$1[[:space:]]*=" .env; }
set_env() {
  if has_env "$1"; then
    tmp=$(mktemp); awk -v k="$1" -v v="$2" 'BEGIN{FS=OFS="="} $0 ~ "^[[:space:]]*"k"[[:space:]]*=" {print k"="v; next} {print}' .env > "$tmp" && cat "$tmp" > .env && rm -f "$tmp"
  else
    [ -z "$(tail -c1 .env)" ] || echo >> .env
    echo "$1=$2" >> .env
  fi
}
generated=()
for k in POSTGRES_PASSWORD N8N_ENCRYPTION_KEY POLICYFLOW_INGRESS_PASSWORD POLICYFLOW_APP_PASSWORD \
         POLICYFLOW_SEARCH_PASSWORD POLICYFLOW_INGEST_PASSWORD POLICYFLOW_HMAC_SECRET \
         MOCK_API_KEY MOCK_ADMIN_KEY POLICYFLOW_WEBHOOK_KEY; do
  [ -n "$(get_env "$k")" ] || { set_env "$k" "$(secret)"; generated+=("$k"); }
done
for k in OPENAI_API_KEY TELEGRAM_BOT_TOKEN REVIEWER_EMAIL; do has_env "$k" || set_env "$k" ''; done
if [ -z "$(get_env OPENAI_API_KEY)" ] && [ "$YES" = 0 ]; then
  read -r -p 'OpenAI API 키를 입력하세요 (나중에 넣으려면 Enter): ' key
  [ -z "$key" ] || set_env OPENAI_API_KEY "$key"
fi
[ ${#generated[@]} -eq 0 ] || echo "무작위 값으로 채움: ${generated[*]}"

step 'Docker 서비스 시작 (첫 실행은 KURE 모델 다운로드로 몇 분 걸립니다)'
docker compose up -d --build --wait

if n8n_exec n8n list:workflow 2>/dev/null | grep -q PolicyFlowBMain1 && [ "$YES" = 0 ]; then
  read -r -p '이미 PolicyFlow 워크플로우가 있습니다. 저장소 버전으로 덮어쓸까요? (y/N) ' answer
  [[ "$answer" =~ ^[yY] ]] || { echo '중단했습니다.'; exit 0; }
fi

step 'n8n 자격 증명과 워크플로우 가져오기'
cleanup() { docker compose exec -T -u root n8n rm -rf /tmp/pf-setup >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker compose exec -T -u root n8n sh -c 'rm -rf /tmp/pf-setup && mkdir -p /tmp/pf-setup'
docker compose cp .env n8n:/tmp/pf-setup/.env
docker compose cp workspaces n8n:/tmp/pf-setup/workspaces
docker compose cp scripts/setup/build-n8n-import.cjs n8n:/tmp/pf-setup/build.cjs
docker compose exec -T -u root n8n chown -R node:node /tmp/pf-setup
n8n_exec node /tmp/pf-setup/build.cjs /tmp/pf-setup
n8n_exec n8n import:credentials --input=/tmp/pf-setup/out/credentials.json
n8n_exec n8n import:workflow --separate --input=/tmp/pf-setup/out/workflows
cleanup

step '워크플로우 게시 후 n8n 재시작'
for id in PolicyFlowError1 PolicyFlowBRag01 PolicyFlowBApply PolicyFlowBStatus PolicyFlowMain01 PolicyFlowBMain1; do
  n8n_exec n8n publish:workflow --id="$id" || echo "경고: $id 게시 실패. n8n 화면에서 직접 게시하세요." >&2
done
docker compose restart n8n
docker compose up -d --wait n8n

if [ "$SKIP_INGEST" = 0 ]; then
  step 'WF-05 정책 적재 (KURE 임베딩)'
  if out=$(docker compose exec -T -e N8N_RUNNERS_BROKER_PORT=5690 n8n n8n execute --id=PolicyRagIngest1); then
    chunks=$(printf '%s' "$out" | grep -oE '"chunks": *[0-9]+' | tail -n1 | grep -oE '[0-9]+' || true)
    if [ -n "$chunks" ]; then echo "적재 완료: chunks $chunks (기대값 52)"; else echo '적재 명령은 끝났습니다. n8n에서 WF-05 실행 기록의 "적재 합계"를 확인하세요.'; fi
  else
    echo '경고: 정책 적재 실패. n8n에서 WF-05를 열고 Execute workflow를 눌러 주세요.' >&2
  fi
fi

port=$(get_env POLICYFLOW_N8N_PORT); port=${port:-15678}
step '완료'
echo "n8n 편집기: http://localhost:$port  (처음이면 owner 계정을 만드세요)"
echo 'Webhook 키(X-PolicyFlow-Key / Bruno webhookKey): .env의 POLICYFLOW_WEBHOOK_KEY'
[ -n "$(get_env OPENAI_API_KEY)" ] || echo '경고: OPENAI_API_KEY가 비어 있습니다. .env에 넣고 다시 실행하거나 WF-01 모델 노드에 직접 연결하세요.'
echo 'Gmail(WF-04 승인 버튼 메일)은 n8n 화면에서 Gmail OAuth2로 직접 연결합니다.'
[ -n "$(get_env TELEGRAM_BOT_TOKEN)" ] || echo 'Telegram Trigger는 비활성 상태입니다. 봇을 쓰려면 TELEGRAM_BOT_TOKEN을 넣고 다시 실행하세요.'
