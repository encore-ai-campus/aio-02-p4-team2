// PolicyFlow 셋업용 임포트 파일 생성기.
// n8n 컨테이너 안에서 실행합니다. Setup-PolicyFlow.ps1 / setup-policyflow.sh가 호출합니다.
//   입력: <root>/.env, <root>/workspaces/*.json
//   출력: <root>/out/credentials.json, <root>/out/workflows/*.json
// .env 값으로 자격 증명을 만들고, 워크플로우 노드에 자격 증명 ID를 붙입니다.
// 비밀값이 든 출력 폴더는 래퍼 스크립트가 실행 후 바로 지웁니다.
"use strict";

const fs = require("fs");
const path = require("path");

const root = process.argv[2] || "/tmp/pf-setup";
const outDir = path.join(root, "out");
const wfOutDir = path.join(outDir, "workflows");

function parseEnv(file) {
  const env = {};
  for (const raw of fs.readFileSync(file, "utf8").split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const eq = line.indexOf("=");
    if (eq < 1) continue;
    const key = line.slice(0, eq).trim();
    let value = line.slice(eq + 1).trim();
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    env[key] = value;
  }
  return env;
}

const env = parseEnv(path.join(root, ".env"));
const need = (key) => {
  if (!env[key]) throw new Error(`.env에 ${key} 값이 없습니다.`);
  return env[key];
};

// ---- 자격 증명 (ID 고정: 다시 실행해도 같은 자격 증명을 덮어씁니다) ----
const pg = (id, name, user, passwordKey) => ({
  id, name, type: "postgres",
  data: { host: "db", port: 5432, database: "policyflow", user, password: need(passwordKey), ssl: "disable" },
});
const header = (id, name, headerName, value) => ({
  id, name, type: "httpHeaderAuth", data: { name: headerName, value },
});

const CRED = {
  pgIngress: pg("pfSetupPgIngress", "PolicyFlow DB · ingress", "policyflow_ingress", "POLICYFLOW_INGRESS_PASSWORD"),
  pgApp: pg("pfSetupPgApp0001", "PolicyFlow DB · app", "policyflow_app", "POLICYFLOW_APP_PASSWORD"),
  pgSearch: pg("pfSetupPgSearch1", "PolicyFlow DB · search", "policyflow_search", "POLICYFLOW_SEARCH_PASSWORD"),
  pgIngest: pg("pfSetupPgIngest1", "PolicyFlow DB · ingest", "policyflow_ingest", "POLICYFLOW_INGEST_PASSWORD"),
  webhookKey: header("pfSetupWebhookKy", "PolicyFlow Webhook Key", "X-PolicyFlow-Key", need("POLICYFLOW_WEBHOOK_KEY")),
  mockApi: header("pfSetupMockApiKy", "PolicyFlow Mock API Key", "X-API-Key", need("MOCK_API_KEY")),
  mockAdmin: header("pfSetupMockAdmin", "PolicyFlow Mock Admin Key", "X-Admin-Key", need("MOCK_ADMIN_KEY")),
  hmac: { id: "pfSetupHmacCrypt", name: "PolicyFlow Session HMAC", type: "crypto", data: { hmacSecret: need("POLICYFLOW_HMAC_SECRET") } },
};
if (env.OPENAI_API_KEY) {
  CRED.openai = { id: "pfSetupOpenAi001", name: "PolicyFlow OpenAI", type: "openAiApi", data: { apiKey: env.OPENAI_API_KEY } };
}
if (env.TELEGRAM_BOT_TOKEN) {
  CRED.telegram = { id: "pfSetupTelegram1", name: "PolicyFlow Telegram Bot", type: "telegramApi", data: { accessToken: env.TELEGRAM_BOT_TOKEN } };
}

// ---- 노드 이름 → (노드의 자격 증명 키, 자격 증명) ----
// README "n8n 연결" 표와 같은 매핑입니다. 노드 이름을 바꾸면 여기도 함께 바꿉니다.
const BIND = {
  "PolicyFlowBMain1": {
    "사용자와 이벤트 확인": ["postgres", "pgIngress"],
    "회신 결과 저장": ["postgres", "pgIngress"],
    "세션 HMAC": ["crypto", "hmac"],
    "시연 Webhook": ["httpHeaderAuth", "webhookKey"],
    "기존 규정 Webhook": ["httpHeaderAuth", "webhookKey"],
    "Telegram Trigger": ["telegramApi", "telegram"],
    "Telegram 회신": ["telegramApi", "telegram"],
  },
  "PolicyFlowMain01": {
    "분류 모델": ["openAiApi", "openai"],
    "답변 모델": ["openAiApi", "openai"],
    "검증 모델": ["openAiApi", "openai"],
    "근거로 답변 생성": ["openAiApi", "openai"],
  },
  "PolicyFlowBRag01": {
    "승인 규정 검색": ["postgres", "pgSearch"],
    "시연 승인 조항 조회": ["postgres", "pgSearch"],
  },
  "PolicyFlowBApply": {
    "규칙 판정과 신청 기록": ["postgres", "pgApp"],
    "증빙 자동 접수": ["httpHeaderAuth", "mockAdmin"],
    "승인 요청 시작": ["httpHeaderAuth", "webhookKey"],
  },
  "PolicyFlowBStatus": {
    "상태 검증과 다음 단계": ["postgres", "pgApp"],
    "모의 API 조회": ["httpHeaderAuth", "mockApi"],
    "모의 결정 등록": ["httpHeaderAuth", "mockAdmin"],
    "승인 요청 수신": ["httpHeaderAuth", "webhookKey"],
  },
  "PolicyRagIngest1": {
    "정책 저장과 활성화": ["postgres", "pgIngest"],
  },
  "PolicyFlowError1": {
    "업무 오류 기록": ["postgres", "pgApp"],
  },
};

fs.rmSync(outDir, { recursive: true, force: true });
fs.mkdirSync(wfOutDir, { recursive: true });

const skipped = [];
const files = fs.readdirSync(path.join(root, "workspaces")).filter((f) => f.endsWith(".json")).sort();
const seen = new Set();
for (const file of files) {
  const wf = JSON.parse(fs.readFileSync(path.join(root, "workspaces", file), "utf8"));
  const map = BIND[wf.id];
  if (!map) throw new Error(`${file}: 알 수 없는 워크플로우 ID ${wf.id}`);
  seen.add(wf.id);
  const names = new Set(wf.nodes.map((n) => n.name));
  for (const [nodeName, [credKey, credRef]] of Object.entries(map)) {
    if (!names.has(nodeName)) throw new Error(`${file}: 노드 "${nodeName}"을(를) 찾을 수 없습니다. BIND 매핑을 확인하세요.`);
    const cred = CRED[credRef];
    if (!cred) { skipped.push(`${wf.name} › ${nodeName}`); continue; }
    const node = wf.nodes.find((n) => n.name === nodeName);
    node.credentials = { ...(node.credentials || {}), [credKey]: { id: cred.id, name: cred.name } };
  }
  // 봇 토큰이 없으면 Telegram Trigger를 비활성화해 WF-00의 Webhook만으로 게시할 수 있게 합니다.
  if (!CRED.telegram && wf.id === "PolicyFlowBMain1") {
    wf.nodes.find((n) => n.name === "Telegram Trigger").disabled = true;
  }
  if (env.REVIEWER_EMAIL && wf.id === "PolicyFlowBStatus") {
    const text = JSON.stringify(wf).split("reviewer@example.com").join(env.REVIEWER_EMAIL);
    Object.assign(wf, JSON.parse(text));
  }
  wf.active = false;
  fs.writeFileSync(path.join(wfOutDir, file), JSON.stringify(wf, null, 2));
}
for (const id of Object.keys(BIND)) {
  if (!seen.has(id)) throw new Error(`workspaces 폴더에 워크플로우 ${id}가 없습니다.`);
}

fs.writeFileSync(path.join(outDir, "credentials.json"), JSON.stringify(Object.values(CRED), null, 2));

console.log(`자격 증명 ${Object.keys(CRED).length}개, 워크플로우 ${files.length}개 준비 완료`);
if (skipped.length) {
  console.log("다음 노드는 값이 없어 연결하지 않았습니다 (n8n 화면에서 직접 연결):");
  for (const s of skipped) console.log(`  - ${s}`);
}
