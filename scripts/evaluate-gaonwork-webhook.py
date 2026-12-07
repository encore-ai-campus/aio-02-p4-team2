"""Measure complete employee webhook responses, exact sources and required facts."""
import argparse
import hashlib
import json
import os
from pathlib import Path
from time import perf_counter
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import Request, urlopen


def evaluate(base, key, cases):
    if urlsplit(base).hostname not in {"localhost", "127.0.0.1", "::1"}:
        raise ValueError("The simulation evaluator requires loopback.")
    rows = []
    for case in cases:
        if (case.get("scope"),case.get("audience"),case.get("as_of")) != ("SME-01","employee","2027-01-01"):
            raise ValueError("Non-employee scopes require trusted WF00 boundary fixtures.")
        request = Request(base.rstrip("/") + "/webhook/policyflow-rag", json.dumps(
            {"chatInput": case["question"], **case.get("extra_input", {})}).encode(),
            {"Content-Type": "application/json", "X-PolicyFlow-Key": key})
        start = perf_counter()
        try:
            response = urlopen(request, timeout=30)
        except HTTPError as failure:
            response = failure
        with response:
            response_body = response.read()
            elapsed = (perf_counter() - start) * 1000
            out = json.loads(response_body)
        refs = [f"{Path(s['source_ref']).stem}@{s['version']}:{s['clause']}" for s in out.get("evidence", [])]
        gold = case["gold"]
        found = [x for x in case.get("facts", []) if x in out.get("reply", "")]
        dispositions = {"answered": "ok", "anchored": "ok", "insufficient": "no_evidence"}
        verdict = dispositions.get(case["verdict"],case["verdict"])
        accurate = out.get("status") == verdict and set(refs) == set(gold) and len(found) == len(case["facts"])
        rows.append({"id":case["id"],"group":case.get("group"),"expected":verdict,"gold":gold,"http":response.status,
                     "actual":out.get("status"),"code":out.get("code"),"employee_refs":refs,"required_facts":case["facts"],
                     "found_facts":found,"reply":out.get("reply",""),"ms":round(elapsed,2),"accurate":accurate,
                     "useful_within_5s":accurate and elapsed<=5000})
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url",required=True)
    parser.add_argument("--cases",nargs="+",type=Path,required=True)
    parser.add_argument("--out",type=Path,required=True)
    args=parser.parse_args()
    cases=[json.loads(line) for path in args.cases for line in path.read_text(encoding="utf-8-sig").splitlines() if line.strip()]
    rows=evaluate(args.url,os.environ["POLICYFLOW_TEST_HEADER"],cases)
    record={"datasets":{path.name:hashlib.sha256(path.read_bytes()).hexdigest() for path in args.cases},
            "scope":"Authenticated local n8n WF00, full response wall time","rows":rows}
    args.out.write_text(json.dumps(record,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(json.dumps({"n":len(rows),"accurate":sum(x["accurate"] for x in rows),
                      "useful_within_5s":sum(x["useful_within_5s"] for x in rows),
                      "failed_ids":[x['id'] for x in rows if not x["accurate"]]}))


if __name__ == "__main__":
    main()
