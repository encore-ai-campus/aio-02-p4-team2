"""PolicyFlow's synthetic evidence, HR decision and payment calendar API."""

import hmac
import json
import os
import re
import sqlite3
import time
from contextlib import closing, contextmanager
from datetime import date, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
from uuid import UUID

READ_ROUTES = {
    "/evidence": ("evidence", "claim_id"),
    "/hr/decisions": ("decision", "claim_id"),
    "/expense-calendar": ("calendar", "month"),
}
WRITE_ROUTES = {
    "/admin/evidence": "evidence",
    "/admin/decisions": "decision",
    "/admin/calendar": "calendar",
}
FAULTS = {"401", "403", "429", "500", "503", "timeout", "undecided"}
REJECTION_REASONS = {
    "evidence_unverifiable": "모의 증빙을 확인할 수 없습니다.",
    "policy_not_met": "시연용 지급 규정에 맞지 않습니다.",
    "review_rejected": "인사팀이 시연 신청을 반려했습니다.",
}
MAX_BODY_BYTES = 8192
TIMEOUT_SECONDS = 6


class ApiError(Exception):
    def __init__(self, status, code):
        super().__init__(code)
        self.status = status
        self.code = code


def claim_id(value):
    try:
        result = str(UUID(value))
    except (TypeError, ValueError, AttributeError):
        raise ApiError(400, "invalid_claim_id") from None
    if result != value:
        raise ApiError(400, "invalid_claim_id")
    return result


def month(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]{4}-(0[1-9]|1[0-2])", value):
        raise ApiError(400, "invalid_month")
    if value.startswith("0000"):
        raise ApiError(400, "invalid_month")
    return value


def event_key(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9._:-]{1,96}", value):
        raise ApiError(400, "invalid_event_id")
    return value


def pending_record(kind, lookup_key):
    if kind == "evidence":
        return {"claim_id": lookup_key, "received": False}
    if kind == "decision":
        return {"claim_id": lookup_key, "decision": "pending"}
    return {"month": lookup_key, "status": "pending", "pay_date": None}


def fixture_record(kind, payload, key):
    if kind == "evidence":
        lookup_key = claim_id(payload.get("claim_id"))
        seen_claim_id = claim_id(payload.get("reported_claim_id", lookup_key))
        attachment_ok = payload.get("attachment_ok")
        if type(attachment_ok) is not bool:
            raise ApiError(400, "invalid_attachment_result")
        return lookup_key, {
            "claim_id": seen_claim_id,
            "event_id": key,
            "received": True,
            "attachment_ok": attachment_ok,
            "evidence_ref": f"mock:{key}",
        }

    if kind == "decision":
        lookup_key = claim_id(payload.get("claim_id"))
        decision = payload.get("decision")
        record = {"claim_id": lookup_key, "event_id": key, "decision": decision}
        if decision == "approve":
            try:
                approved_at = datetime.fromisoformat(payload.get("approved_at", ""))
                if approved_at.utcoffset() is None:
                    raise ValueError
            except (TypeError, ValueError):
                raise ApiError(400, "invalid_approval_date") from None
            record["approved_at"] = approved_at.isoformat()
        elif decision == "reject":
            reason_code = payload.get("reason_code")
            if not isinstance(reason_code, str) or reason_code not in REJECTION_REASONS:
                raise ApiError(400, "invalid_rejection_reason")
            record.update(reason_code=reason_code, reason=REJECTION_REASONS[reason_code])
        else:
            raise ApiError(400, "invalid_decision")
        return lookup_key, record

    lookup_key = month(payload.get("month"))
    try:
        raw_date = payload.get("pay_date")
        pay_date = date.fromisoformat(raw_date).isoformat()
        if raw_date != pay_date or pay_date[:7] != lookup_key:
            raise ValueError
    except (TypeError, ValueError):
        raise ApiError(400, "invalid_pay_date") from None
    return lookup_key, {"month": lookup_key, "status": "scheduled", "pay_date": pay_date}


class State:
    def __init__(self, path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript("""
                CREATE TABLE IF NOT EXISTS records (
                    kind TEXT NOT NULL,
                    lookup_key TEXT NOT NULL,
                    event_id TEXT NOT NULL,
                    payload TEXT NOT NULL,
                    PRIMARY KEY (kind, event_id)
                );
                CREATE INDEX IF NOT EXISTS records_by_lookup ON records (kind, lookup_key);
                CREATE UNIQUE INDEX IF NOT EXISTS one_result
                    ON records (kind, lookup_key) WHERE kind IN ('decision', 'calendar');
                CREATE TABLE IF NOT EXISTS faults (
                    kind TEXT PRIMARY KEY,
                    mode TEXT NOT NULL,
                    remaining INTEGER NOT NULL CHECK (remaining > 0)
                );
            """)

    @contextmanager
    def connect(self):
        with closing(sqlite3.connect(self.path, timeout=5)) as connection:
            with connection:
                yield connection

    def create(self, kind, lookup_key, key, record):
        with self.connect() as db:
            db.execute("BEGIN IMMEDIATE")
            existing = db.execute(
                "SELECT payload FROM records WHERE kind = ? AND event_id = ?",
                (kind, key),
            ).fetchone()
            if existing is None and kind != "evidence":
                existing = db.execute(
                    "SELECT payload FROM records WHERE kind = ? AND lookup_key = ?",
                    (kind, lookup_key),
                ).fetchone()
            if existing is not None:
                return 409, json.loads(existing[0])
            db.execute(
                "INSERT INTO records (kind, lookup_key, event_id, payload) VALUES (?, ?, ?, ?)",
                (kind, lookup_key, key, json.dumps(record, ensure_ascii=False)),
            )
        return 201, record

    def read(self, kind, lookup_key):
        with self.connect() as db:
            row = db.execute(
                """SELECT payload FROM records WHERE kind = ? AND lookup_key = ?
                   ORDER BY rowid DESC LIMIT 1""",
                (kind, lookup_key),
            ).fetchone()
        return json.loads(row[0]) if row else pending_record(kind, lookup_key)

    def set_fault(self, kind, mode, count):
        with self.connect() as db:
            if count == 0:
                db.execute("DELETE FROM faults WHERE kind = ?", (kind,))
            else:
                db.execute(
                    """INSERT INTO faults (kind, mode, remaining) VALUES (?, ?, ?)
                       ON CONFLICT(kind) DO UPDATE SET mode=excluded.mode, remaining=excluded.remaining""",
                    (kind, mode, count),
                )

    def next_fault(self, kind):
        with self.connect() as db:
            db.execute("BEGIN IMMEDIATE")
            row = db.execute("SELECT mode, remaining FROM faults WHERE kind = ?", (kind,)).fetchone()
            if row is None:
                return None
            mode, remaining = row
            if remaining == 1:
                db.execute("DELETE FROM faults WHERE kind = ?", (kind,))
            else:
                db.execute("UPDATE faults SET remaining = remaining - 1 WHERE kind = ?", (kind,))
            return mode


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        # Test payloads and credentials must stay out of access logs.
        return

    def send_json(self, status, data):
        body = json.dumps({**data, "mock": True}, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        if status == 429:
            self.send_header("Retry-After", "1")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def send_error(self, code, message=None, explain=None):
        self.send_json(code, {"error": "unsupported_request"})

    def require_key(self, admin=False):
        key_name = "X-Admin-Key" if admin else "X-API-Key"
        expected = self.server.admin_key if admin else self.server.read_key
        provided = self.headers.get(key_name, "").encode("utf-8")
        if hmac.compare_digest(provided, expected):
            return
        other_name = "X-API-Key" if admin else "X-Admin-Key"
        other_key = self.server.read_key if admin else self.server.admin_key
        other_value = self.headers.get(other_name, "").encode("utf-8")
        if hmac.compare_digest(provided, other_key) or hmac.compare_digest(other_value, other_key):
            raise ApiError(403, "wrong_key_scope")
        raise ApiError(401, "invalid_key")

    def read_payload(self):
        if self.headers.get_content_type() != "application/json":
            raise ApiError(415, "json_required")
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            raise ApiError(400, "invalid_length") from None
        if length > MAX_BODY_BYTES:
            raise ApiError(413, "body_too_large")
        if length <= 0:
            raise ApiError(400, "body_required")
        try:
            payload = json.loads(self.rfile.read(length))
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise ApiError(400, "invalid_json") from None
        if not isinstance(payload, dict):
            raise ApiError(400, "object_required")
        return payload

    def read_route(self, url):
        if url.path == "/health":
            return 200, {"status": "ok"}
        if url.path not in READ_ROUTES:
            raise ApiError(404, "unknown_route")
        self.require_key()
        kind, field = READ_ROUTES[url.path]
        query = parse_qs(url.query, keep_blank_values=True)
        if set(query) != {field} or len(query[field]) != 1:
            raise ApiError(400, "invalid_query")
        lookup_key = month(query[field][0]) if kind == "calendar" else claim_id(query[field][0])
        mode = self.server.state.next_fault(kind)
        if mode == "undecided":
            return 200, pending_record(kind, lookup_key)
        if mode == "timeout":
            time.sleep(TIMEOUT_SECONDS)
            raise ApiError(504, "fault_timeout")
        if mode:
            raise ApiError(int(mode), f"fault_{mode}")
        return 200, self.server.state.read(kind, lookup_key)

    def write_route(self, url):
        if url.query or url.path not in {*WRITE_ROUTES, "/admin/faults"}:
            raise ApiError(404, "unknown_route")
        self.require_key(admin=True)
        payload = self.read_payload()
        if url.path == "/admin/faults":
            kind, mode, count = payload.get("route"), payload.get("mode"), payload.get("uses", 1)
            if kind not in ("evidence", "decision", "calendar"):
                raise ApiError(400, "invalid_fault_route")
            if not isinstance(mode, str) or mode not in FAULTS or type(count) is not int or not 0 <= count <= 100:
                raise ApiError(400, "invalid_fault")
            self.server.state.set_fault(kind, mode, count)
            return 200, {"route": kind, "mode": mode, "uses": count}

        kind = WRITE_ROUTES[url.path]
        key = event_key(self.headers.get("Idempotency-Key"))
        lookup_key, record = fixture_record(kind, payload, key)
        return self.server.state.create(kind, lookup_key, key, record)

    def handle_route(self, route):
        try:
            status, data = route(urlsplit(self.path))
        except ApiError as error:
            status, data = error.status, {"error": error.code}
        except (OSError, sqlite3.Error, ValueError):
            status, data = 500, {"error": "internal_error"}
        try:
            self.send_json(status, data)
        except (BrokenPipeError, ConnectionResetError):
            return

    def do_GET(self):
        self.handle_route(self.read_route)

    def do_POST(self):
        self.handle_route(self.write_route)


def main():
    read_key = os.environ["MOCK_API_KEY"].encode("utf-8")
    admin_key = os.environ["MOCK_ADMIN_KEY"].encode("utf-8")
    if not read_key or not admin_key or hmac.compare_digest(read_key, admin_key):
        raise ValueError("Set distinct mock read and admin keys")
    path = Path(os.environ.get("MOCK_STATE_DB", "/state/policyflow.sqlite3"))
    with ThreadingHTTPServer(("0.0.0.0", 8000), Handler) as server:
        server.read_key = read_key
        server.admin_key = admin_key
        server.state = State(path)
        server.serve_forever()


if __name__ == "__main__":
    main()
