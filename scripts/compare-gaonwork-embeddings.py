"""Compare stored-shape raw cosine on identical, approved WF-05 chunks and questions."""

import argparse
import json
import math
from pathlib import Path
import time
from urllib.request import Request, urlopen

KURE = "kure-v1@713cb98d202144a8b153da9fe023a4304a7fd097"
OPENAI = "text-embedding-3-large"
DIMENSIONS = 1536


def load_jsonl(path):
    return [json.loads(line) for line in path.read_text(encoding="utf-8-sig").splitlines() if line.strip()]


def validate_vectors(vectors, count):
    if len(vectors) != count or any(
        not isinstance(v, list) or len(v) != DIMENSIONS or not all(math.isfinite(x) for x in v) or not math.hypot(*v)
        for v in vectors
    ):
        raise ValueError("Missing or invalid embedding vectors")
    norms = [math.hypot(*vector) for vector in vectors]
    return [[value / norm for value in vector] for vector, norm in zip(vectors, norms, strict=True)]


def local_vectors(texts, url):
    if not url.startswith(("http://127.0.0.1:", "http://localhost:")):
        raise ValueError("The comparison endpoint must be local")
    vectors, elapsed = [], []
    for start in range(0, len(texts), 16):
        batch = texts[start:start + 16]
        request = Request(url.rstrip("/") + "/v1/embeddings", method="POST",
                          headers={"Content-Type": "application/json"},
                          data=json.dumps({"model": KURE, "dimensions": DIMENSIONS, "input": batch},
                                          ensure_ascii=False).encode())
        window = time.perf_counter()
        with urlopen(request, timeout=150) as response:
            body = json.load(response)
        elapsed.append(round(time.perf_counter() - window, 4))
        if body["model"] != KURE or [item["index"] for item in body["data"]] != list(range(len(batch))):
            raise ValueError("Unexpected model ID or incomplete embedding response")
        for item in body["data"]:
            vector = item["embedding"]
            if len(vector) != DIMENSIONS or any(vector[1024:]):
                raise ValueError("KURE padding contract mismatch")
            vectors.append(vector)
    return vectors, elapsed


def rank(chunks, cases, vectors, threshold):
    documents = vectors[:len(chunks)]
    queries = vectors[len(chunks):]
    output = []
    for row, query in zip(cases, queries, strict=True):
        ranks = sorted(
            [(chunk["ref"], chunk["part"], sum(a * b for a, b in zip(query, vector, strict=True)))
             for chunk, vector in zip(chunks, documents, strict=True)],
            key=lambda r: (-r[2], r[0], r[1]),
        )
        unique = {}
        for ref, part, score in ranks:
            unique.setdefault(ref, {"ref": ref, "part": part, "cosine": score})
        candidates = list(unique.values())
        top4 = candidates[:4]
        gold = set(row["gold"])
        output.append({
            "id": row["id"], "verdict": row["verdict"], "gold": sorted(gold), "raw_top4": top4,
            "returned_at_cutoff": [item for item in top4 if item["cosine"] >= threshold],
        })
    return output


def summarize(rows):
    return {
        "questions": len(rows), "positive_questions": sum(bool(row["gold"]) for row in rows),
        "required_refs": sum(len(row["gold"]) for row in rows),
        "raw_top1_gold": sum(len(set(row["gold"]) & {r["ref"] for r in row["raw_top4"][:1]}) for row in rows),
        "raw_top4_gold": sum(len(set(row["gold"]) & {r["ref"] for r in row["raw_top4"]}) for row in rows),
        "cutoff_top4_gold": sum(len(set(row["gold"]) & {r["ref"] for r in row["returned_at_cutoff"]}) for row in rows),
        "without_gold_candidates_at_cutoff": sum(not row["gold"] and bool(row["returned_at_cutoff"]) for row in rows),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--chunks", type=Path, required=True)
    parser.add_argument("--cases", type=Path, required=True)
    parser.add_argument("--local-url", default="http://127.0.0.1:58095")
    parser.add_argument("--openai-json", type=Path, help="Local ignored provider output, same input array order")
    parser.add_argument("--write-inputs", type=Path, help="Write exact ordered text inputs and exit")
    parser.add_argument("--local-json", type=Path, help="Reuse local ignored KURE output from identical inputs")
    parser.add_argument("--save-local-json", type=Path)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--kure-cutoff", type=float, default=0.5)
    parser.add_argument("--openai-cutoff", type=float, default=0.55)
    args = parser.parse_args()
    chunks = load_jsonl(args.chunks)
    cases = load_jsonl(args.cases)
    if not chunks or not cases or any(set(row["gold"]) - {item["ref"] for item in chunks} for row in cases):
        raise SystemExit("Corpus or gold evidence IDs are invalid")
    texts = [row["text"] for row in chunks] + [row.get("search_query", row["question"]) for row in cases]
    if args.write_inputs:
        args.write_inputs.write_text(json.dumps(texts, ensure_ascii=False), encoding="utf-8")
        return
    if args.report is None:
        parser.error("provide --report")
    import hashlib
    inputs_hash = hashlib.sha256(json.dumps(texts, ensure_ascii=False, separators=(",", ":")).encode()).hexdigest()

    def read_cached(path):
        stored = json.loads(path.read_text(encoding="utf-8-sig"))
        if stored.get("inputs_sha256") != inputs_hash:
            raise ValueError("Cached vectors do not match the current exact text inputs")
        return stored

    if args.local_json:
        stored = read_cached(args.local_json)
        local, timings = stored["vectors"], stored.get("request_seconds", [])
    else:
        local, timings = local_vectors(texts, args.local_url)
    if args.save_local_json:
        args.save_local_json.write_text(json.dumps({"inputs_sha256": inputs_hash, "vectors": local,
                                                   "request_seconds": timings}), encoding="utf-8")
    models = {KURE: (local, args.kure_cutoff, timings)}
    if args.openai_json:
        stored = read_cached(args.openai_json)
        models[OPENAI] = (stored["vectors"], args.openai_cutoff, stored.get("request_seconds", []))
    report = {"inputs_sha256": inputs_hash, "clauses": len({c["ref"] for c in chunks}), "chunks": len(chunks),
              "dimensions": DIMENSIONS, "evidence": "raw cosine, exact WF-05 chunks, no answer or latency evaluation",
              "models": {}}
    for name, (vectors, threshold, request_times) in models.items():
        rows = rank(chunks, cases, validate_vectors(vectors, len(texts)), threshold)
        report["models"][name] = {"summary": summarize(rows), "threshold": threshold,
                                  "embedding_request_seconds": request_times, "rows": rows}
    args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({name: info["summary"] for name, info in report["models"].items()}, ensure_ascii=False))


if __name__ == "__main__":
    main()
