"""Check published ports and real n8n-reported URLs without registering any workflow."""
import argparse
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import uuid

ROOT = Path(__file__).resolve().parents[1]
PUBLIC = "https://example.invalid/policyflow/"
TEST_PORT = 16543


def docker(command, env=None):
    proc = subprocess.run(["docker", *command], cwd=ROOT, env=env, capture_output=True,
                          encoding="utf-8", timeout=210)
    if proc.returncode:
        # Docker configuration and credentials must never be written to the test report.
        raise RuntimeError("Docker command failed in the isolated port test: " + " ".join(command[:2]))
    return proc.stdout.strip()


def ephemeral_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def request(base, path, payload=None, cookie=None):
    headers = {"Content-Type": "application/json"}
    if cookie:
        headers["Cookie"] = cookie
    data = json.dumps(payload).encode() if payload is not None else None
    with urlopen(Request(base+path, data, headers), timeout=15) as response:
        content = response.read()
        return response.status, content, response.headers.get("Set-Cookie", "").split(";", 1)[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="Create and remove an isolated localhost Compose stack.")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    project = "policyflow-port-check-" + uuid.uuid4().hex[:10]
    env = os.environ.copy()
    for key in ("COMPOSE_ENV_FILES", "COMPOSE_FILE", "COMPOSE_PROFILES", "COMPOSE_PROJECT_NAME"):
        env.pop(key, None)
    # Use independent disposable configuration. No user credentials are required.
    for key in ("POSTGRES_PASSWORD", "N8N_ENCRYPTION_KEY", "POLICYFLOW_INGRESS_PASSWORD",
                "POLICYFLOW_APP_PASSWORD", "POLICYFLOW_SEARCH_PASSWORD", "POLICYFLOW_INGEST_PASSWORD",
                "POLICYFLOW_HMAC_SECRET", "MOCK_API_KEY", "MOCK_ADMIN_KEY"):
        env[key] = secrets.token_hex(32)
    env["POSTGRES_USER"] = "n8n"
    ports = {TEST_PORT}
    for key in ("POLICYFLOW_DB_PORT", "POLICYFLOW_MOCK_PORT"):
        port = ephemeral_port()
        while port in ports:
            port = ephemeral_port()
        ports.add(port)
        env[key] = str(port)
    label = ["--filter", "label=com.docker.compose.project=" + project]
    report = {"compose": [], "live": []}
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        dotenv = folder / "ports.env"
        override = folder / "quiet.yml"
        override.write_text("services:\n  n8n:\n    depends_on: !override {db: {condition: service_healthy}}\n    environment:\n      N8N_DIAGNOSTICS_ENABLED: 'false'\n"
                            "      N8N_VERSION_NOTIFICATIONS_ENABLED: 'false'\n      N8N_TEMPLATES_ENABLED: 'false'\n", encoding="utf-8")
        cmd = ["compose", "-p", project, "--project-directory", str(ROOT), "--env-file", str(dotenv),
               "-f", str(ROOT/"compose.yml"), "-f", str(override)]
        for key in ("POLICYFLOW_N8N_PORT", "N8N_WEBHOOK_URL"):
            env.pop(key, None)

        def configure(port, webhook):
            dotenv.write_text((f"POLICYFLOW_N8N_PORT={port}\n" if port is not None else "")
                              + f"N8N_WEBHOOK_URL={webhook}\n", encoding="utf-8")
            n8n = json.loads(docker([*cmd,"config","--format","json"],env))["services"]["n8n"]
            expected = port or 15678
            local = f"http://localhost:{expected}"
            assert n8n["ports"][0]["host_ip"] == "127.0.0.1"
            assert str(n8n["ports"][0]["published"]) == str(expected)
            assert n8n["environment"]["N8N_EDITOR_BASE_URL"] == local
            runtime = {"N8N_EDITOR_BASE_URL": local, "N8N_WEBHOOK_URL": n8n["environment"]["N8N_WEBHOOK_URL"]}
            proc = subprocess.run(["node", str(ROOT/"scripts/n8n-webhook-url.cjs")],
                                  capture_output=True, encoding="utf-8", env={**env,**runtime}, check=True)
            configured = PUBLIC if webhook == PUBLIC else local + "/"
            assert proc.stdout == configured
            return {"port": expected, "editor": local, "webhook": configured,
                    "input": webhook or "(empty)", "internal_port": n8n["ports"][0]["target"]}

        for port, webhook in [(None,""),(15679,""),(TEST_PORT,"http://localhost:15679/"),(TEST_PORT,PUBLIC)]:
            report["compose"].append(configure(port,webhook))
        if args.live:
            for resource in (["ps","-aq"],["volume","ls","-q"],["network","ls","-q"]):
                if docker([*resource,*label]):
                    raise RuntimeError("Refusing to reuse an existing test project.")
            with socket.socket() as available:
                available.bind(("127.0.0.1",TEST_PORT))
            owner = {"email":"port-check@example.invalid", "password":"Pf!"+secrets.token_urlsafe(22)+"7x",
                     "firstName":"Local","lastName":"PortCheck"}
            try:
                for i, explicit in enumerate(("http://localhost:15679/", PUBLIC)):
                    expected = configure(TEST_PORT,explicit)
                    docker([*cmd,"up","-d","--wait","--wait-timeout","150","n8n","mock-api"],env)
                    bound = docker([*cmd,"port","n8n","5678"],env)
                    assert bound == f"127.0.0.1:{TEST_PORT}"
                    base = "http://" + bound
                    if i == 0:
                        _, _, cookie = request(base,"/rest/owner/setup",owner)
                    else:
                        _, _, cookie = request(base,"/rest/login",{"emailOrLdapLoginId":owner["email"],"password":owner["password"]})
                    if not cookie:raise RuntimeError("Fixture did not authenticate its owner.")
                    _, body, _ = request(base,"/rest/settings",cookie=cookie)
                    settings = json.loads(body)["data"]
                    actual = {k:settings.get(k) for k in ("urlBaseEditor","urlBaseWebhook","urlBaseWebhookTest","endpointWebhook","endpointWebhookTest")}
                    assert actual["urlBaseEditor"].rstrip("/") == expected["editor"]
                    assert actual["urlBaseWebhook"].rstrip("/") == expected["webhook"].rstrip("/")
                    # n8n may return one shared base and an empty per-test override.
                    assert (actual["urlBaseWebhookTest"] or actual["urlBaseWebhook"]).rstrip("/") == expected["webhook"].rstrip("/")
                    routes = {}
                    for key in ("endpointWebhook", "endpointWebhookTest"):
                        try:
                            request(base, "/"+actual[key]+"/unregistered-port-check", {})
                        except HTTPError as err:
                            if err.code != 404:raise
                            message=json.loads(err.read()).get("message","")
                            if "webhook" not in message.lower():raise RuntimeError("Unrecognized route response")
                            routes[key]=err.code
                        else:raise RuntimeError("An unregistered workflow unexpectedly ran.")
                    mock = "http://127.0.0.1:"+env["POLICYFLOW_MOCK_PORT"]
                    report["live"].append({"mode":"local" if i==0 else "explicit_public",
                        "readiness":request(base,"/healthz/readiness")[0],"editor_http":request(base,"/")[0],
                        "mock_health":request(mock,"/health")[0],"published_loopback":bound,
                        "settings":actual,"unregistered_routes":routes})
                    print("Verified isolated " + report["live"][-1]["mode"] + " settings",flush=True)
            finally:
                # Only the freshly generated project owns these containers and volumes.
                docker([*cmd,"down","--volumes"],env)
            report["cleanup"] = not any(docker([*resource,*label]) for resource in (["ps","-aq"],["volume","ls","-q"],["network","ls","-q"]))
            assert report["cleanup"]
    rendered = json.dumps(report, ensure_ascii=False, indent=2)+"\n"
    if args.output:
        args.output.parent.mkdir(parents=True,exist_ok=True)
        args.output.write_text(rendered,encoding="utf-8")
    print(rendered)


if __name__ == "__main__":
    main()
