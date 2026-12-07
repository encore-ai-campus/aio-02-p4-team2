"""Compose-internal OpenAI-compatible KURE-v1 embedding adapter."""

import argparse
import json
import math
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REPOSITORY = "nlpai-lab/KURE-v1"
REVISION = "713cb98d202144a8b153da9fe023a4304a7fd097"
MODEL_ID = f"kure-v1@{REVISION}"
NATIVE_DIMENSIONS = 1024
STORAGE_DIMENSIONS = 1536
BATCH_LIMIT = 32
TEXT_LIMIT = 20_000
BODY_LIMIT = 256_000


def parse_input(payload):
    if not isinstance(payload, dict):
        raise ValueError("invalid_request")
    if payload.get("model") != MODEL_ID or payload.get("dimensions", STORAGE_DIMENSIONS) != STORAGE_DIMENSIONS:
        raise ValueError("unsupported_model_or_dimensions")
    texts = payload.get("input")
    if isinstance(texts, str):
        texts = [texts]
    if not isinstance(texts, list) or not 1 <= len(texts) <= BATCH_LIMIT:
        raise ValueError("invalid_input")
    if any(not isinstance(text, str) or not text.strip() or len(text) > TEXT_LIMIT for text in texts):
        raise ValueError("invalid_input")
    return texts


def pad_vectors(vectors, count):
    if len(vectors) != count:
        raise ValueError("invalid_model_output")
    output = []
    for index, source in enumerate(vectors):
        vector = [float(value) for value in source]
        if (
            len(vector) != NATIVE_DIMENSIONS
            or not all(math.isfinite(value) for value in vector)
            or not math.isclose(math.hypot(*vector), 1.0, rel_tol=1e-4)
        ):
            raise ValueError("invalid_model_output")
        output.append({
            "object": "embedding", "index": index,
            "embedding": vector + [0.0] * (STORAGE_DIMENSIONS - NATIVE_DIMENSIONS),
        })
    return output


class EmbeddingService:
    def __init__(self, model):
        self.model = model
        self.inference_lock = threading.Lock()

    def embed(self, texts):
        with self.inference_lock:
            vectors = self.model.encode(
                texts, batch_size=8, normalize_embeddings=True, show_progress_bar=False,
            )
        return {"object": "list", "model": MODEL_ID, "data": pad_vectors(vectors, len(texts))}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass  # Request bodies, paths and headers are not part of the service logs.

    def send_json(self, status, result):
        data = json.dumps(result, allow_nan=False, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path != "/health":
            self.send_json(404, {"error": {"code": "not_found"}})
            return
        self.send_json(200, {
            "status": "ok", "model": MODEL_ID, "revision": REVISION,
            "native_dimensions": NATIVE_DIMENSIONS, "dimensions": STORAGE_DIMENSIONS,
        })

    def do_POST(self):
        if self.path != "/v1/embeddings":
            self.send_json(404, {"error": {"code": "not_found"}})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= BODY_LIMIT:
                self.send_json(413, {"error": {"code": "invalid_size"}})
                return
            payload = json.loads(self.rfile.read(length))
            texts = parse_input(payload)
        except (ValueError, UnicodeError):
            self.send_json(400, {"error": {"code": "invalid_request"}})
            return
        try:
            result = self.server.service.embed(texts)
        except Exception:
            self.send_json(503, {"error": {"code": "embedding_unavailable"}})
            return
        self.send_json(200, result)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8090)
    parser.add_argument("--offline", action="store_true")
    args = parser.parse_args()
    os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
    os.environ.setdefault("HF_HUB_DISABLE_IMPLICIT_TOKEN", "1")
    import torch
    from huggingface_hub import snapshot_download
    from sentence_transformers import SentenceTransformer

    torch.set_num_threads(min(4, os.cpu_count() or 1))
    model_files = snapshot_download(
        REPOSITORY, revision=REVISION, local_files_only=args.offline,
        allow_patterns=["*.json", "1_Pooling/*", "model.safetensors"],
    )
    model = SentenceTransformer(
        model_files, device="cpu", local_files_only=True, trust_remote_code=False,
        model_kwargs={"use_safetensors": True},
    )
    if model.get_embedding_dimension() != NATIVE_DIMENSIONS:
        raise SystemExit("Unexpected KURE embedding dimensions")
    service = EmbeddingService(model)
    service.embed(["정책 문서 검색 준비 확인"])
    server = ThreadingHTTPServer((args.host, args.port), Handler)
    server.service = service
    print(f"Ready: {MODEL_ID}, native={NATIVE_DIMENSIONS}, storage={STORAGE_DIMENSIONS}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
