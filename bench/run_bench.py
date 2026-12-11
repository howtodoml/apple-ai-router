"""Benchmark the same questions across on-device, Private Cloud Compute and cloud models.

Every target is reached through an OpenAI-style Chat Completions endpoint:
  system  - Apple on-device model, via `fm serve --socket`
  pcc     - Apple model on Private Cloud Compute, via the same `fm serve` socket
  azure   - an Azure OpenAI deployment (optional, configured in .env.local)
  mlx     - a local MLX model served by `mlx_lm.server` (optional, configured in .env.local)

Results go to results/run-<timestamp>.csv and results/run-<timestamp>.md.
Scoring is a keyword or JSON check, so every response is saved for a manual read.
"""
import argparse
import csv
import json
import os
import re
import statistics
import sys
import time
import uuid
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import httpx

ROOT = Path(__file__).resolve().parent
PROJECT = ROOT.parent
TZ = ZoneInfo("America/Toronto")

INSTRUCTIONS = (
    "You answer questions about the benefits plan document provided. "
    "Use only the document. If the answer is not in the document, reply exactly: "
    "Not in the document. Keep answers to one or two sentences."
)


def load_env(path):
    """Read KEY=VALUE lines from a local env file without overriding the real environment."""
    if not path.exists():
        return
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


def build_targets(names, socket_path):
    """Return a dict of target name -> (httpx.Client, url path, model name, extra headers)."""
    targets = {}
    fm_client = None
    for name in names:
        if name in ("system", "pcc"):
            if fm_client is None:
                if not Path(socket_path).exists():
                    sys.exit(f"fm serve socket not found at {socket_path}. Start it with: fm serve --socket {socket_path}")
                fm_client = httpx.Client(transport=httpx.HTTPTransport(uds=socket_path),
                                         base_url="http://localhost", timeout=180)
            targets[name] = (fm_client, "/v1/chat/completions", name, {})
        elif name == "azure":
            endpoint = os.environ.get("AZURE_OPENAI_ENDPOINT", "").rstrip("/")
            key = os.environ.get("AZURE_OPENAI_API_KEY", "")
            deployment = os.environ.get("AZURE_OPENAI_DEPLOYMENT", "")
            version = os.environ.get("AZURE_OPENAI_API_VERSION", "2024-10-21")
            if not (endpoint and key and deployment):
                print("Skipping azure: set AZURE_OPENAI_ENDPOINT, AZURE_OPENAI_API_KEY and AZURE_OPENAI_DEPLOYMENT in .env.local")
                continue
            client = httpx.Client(base_url=endpoint, timeout=180)
            path = f"/openai/deployments/{deployment}/chat/completions?api-version={version}"
            targets[name] = (client, path, deployment, {"api-key": key})
        elif name == "mlx":
            base = os.environ.get("MLX_BASE_URL", "").rstrip("/")
            model = os.environ.get("MLX_MODEL", "")
            if not (base and model):
                print("Skipping mlx: set MLX_BASE_URL and MLX_MODEL in .env.local")
                continue
            client = httpx.Client(base_url=base, timeout=300)
            targets[name] = (client, "/v1/chat/completions", model, {})
        else:
            sys.exit(f"Unknown target: {name}")
    return targets


def score(item, text):
    """Return (passed, note). Keyword groups must each match one variant; JSON must match exactly."""
    if text is None:
        return False, "no response"
    if "expect_json" in item:
        match = re.search(r"\{.*\}", text, re.S)
        if not match:
            return False, "no JSON object found"
        try:
            got = json.loads(match.group(0))
        except json.JSONDecodeError:
            return False, "invalid JSON"
        wrong = [k for k, v in item["expect_json"].items() if got.get(k) != v]
        return (not wrong), ("ok" if not wrong else "wrong: " + ", ".join(wrong))
    low = text.lower()

    def hit(variant):
        pattern = r"(?<![\w.,])" + re.escape(variant.lower()) + r"(?![\w])"
        return re.search(pattern, low) is not None

    missing = [group[0] for group in item["expect_all"] if not any(hit(v) for v in group)]
    return (not missing), ("ok" if not missing else "missing: " + ", ".join(missing))


def ask(target, document, question, max_tokens, cache_bust=False):
    client, path, model, headers = target
    system = INSTRUCTIONS
    if cache_bust:
        # A unique first line means no two requests share a prefix, so a server-side
        # prompt cache (mlx_lm.server keeps one) can't reuse the processed document.
        system = f"Request {uuid.uuid4().hex}.\n" + INSTRUCTIONS
    body = {
        "model": model,
        "messages": [
            {"role": "system", "content": system},
            {"role": "user", "content": f"Document:\n\n{document}\n\nQuestion: {question}"},
        ],
        "max_tokens": max_tokens,
        "temperature": 0,
        "stream": False,
    }
    start = time.perf_counter()
    resp = client.post(path, json=body, headers=headers)
    elapsed = time.perf_counter() - start
    if resp.status_code != 200:
        raise RuntimeError(f"HTTP {resp.status_code}: {resp.text[:200]!r}")
    try:
        data = resp.json()
    except ValueError:
        raise RuntimeError(f"non-JSON reply ({resp.headers.get('content-type')}): {resp.text[:200]!r}")
    text = data["choices"][0]["message"]["content"]
    usage = data.get("usage") or {}
    return text, elapsed, usage.get("prompt_tokens"), usage.get("completion_tokens")


def summarize(rows, targets):
    lines = ["| Target | Passed | Guardrail blocks | Other errors | Median latency (s) | Max latency (s) | Mean prompt tokens | Mean completion tokens |",
             "|---|---|---|---|---|---|---|---|"]
    for name in targets:
        mine = [r for r in rows if r["target"] == name]
        ok = [r for r in mine if r["error"] == ""]
        lat = [float(r["latency_s"]) for r in ok]
        pt = [int(r["prompt_tokens"]) for r in ok if r["prompt_tokens"] not in ("", None)]
        ct = [int(r["completion_tokens"]) for r in ok if r["completion_tokens"] not in ("", None)]
        passed = sum(1 for r in mine if r["passed"] == "yes")
        blocks = sum(1 for r in mine if r["note"] == "guardrail")
        lines.append("| {} | {}/{} | {} | {} | {} | {} | {} | {} |".format(
            name, passed, len(mine), blocks, len(mine) - len(ok) - blocks,
            f"{statistics.median(lat):.2f}" if lat else "-",
            f"{max(lat):.2f}" if lat else "-",
            f"{statistics.mean(pt):.0f}" if pt else "-",
            f"{statistics.mean(ct):.0f}" if ct else "-"))
    return "\n".join(lines)


def main():
    load_env(PROJECT / ".env.local")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--targets", default="system,pcc", help="comma list from: system, pcc, azure, mlx")
    ap.add_argument("--socket", default=os.environ.get("FM_SOCKET", "/tmp/fm.sock"))
    ap.add_argument("--questions", default=str(ROOT / "questions.json"))
    ap.add_argument("--document", default=str(ROOT / "corpus" / "benefits_plan.md"))
    ap.add_argument("--only", default="", help="comma list of question ids to run, e.g. q01,q02")
    ap.add_argument("--max-tokens", type=int, default=300)
    ap.add_argument("--repeats", type=int, default=1, help="ask each question this many times")
    ap.add_argument("--cache-bust", action="store_true",
                    help="start each system message with a unique request id so no prompt prefix is reused")
    args = ap.parse_args()

    names = [n.strip() for n in args.targets.split(",") if n.strip()]
    targets = build_targets(names, args.socket)
    if not targets:
        sys.exit("No targets to run.")
    document = Path(args.document).read_text()
    items = json.loads(Path(args.questions).read_text())
    if args.only:
        keep = {q.strip() for q in args.only.split(",")}
        items = [i for i in items if i["id"] in keep]

    stamp = datetime.now(TZ).strftime("%Y%m%d-%H%M%S")
    out_dir = PROJECT / "results"
    out_dir.mkdir(exist_ok=True)
    rows = []
    for name, target in targets.items():
        for item in [i for i in items for _ in range(args.repeats)]:
            row = {"target": name, "id": item["id"], "task": item["task"], "question": item["question"],
                   "latency_s": "", "prompt_tokens": "", "completion_tokens": "",
                   "passed": "no", "note": "", "error": "", "response": ""}
            try:
                text, elapsed, pt, ct = ask(target, document, item["question"], args.max_tokens, args.cache_bust)
                passed, note = score(item, text)
                row.update(latency_s=f"{elapsed:.3f}", prompt_tokens=pt if pt is not None else "",
                           completion_tokens=ct if ct is not None else "",
                           passed="yes" if passed else "no", note=note, response=text.strip())
            except Exception as exc:  # keep going so one failure doesn't lose the run
                msg = f"{type(exc).__name__}: {exc}"[:300]
                row.update(error=msg, note="guardrail" if "guardrail" in msg.lower() else "error")
            rows.append(row)
            print(f"{name:6} {item['id']}  {row['passed']:3}  {row['latency_s'] or '-':>7}s  {row['note']}  {row['error']}")

    csv_path = out_dir / f"run-{stamp}.csv"
    with csv_path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)

    table = summarize(rows, targets)
    md = [f"# Benchmark run {stamp} (America/Toronto)", "",
          f"Targets: {', '.join(targets)}. Questions: {len(items)}, asked {args.repeats} time(s) each. Document: {Path(args.document).name}. Cache bust: {'on' if args.cache_bust else 'off'}.", "",
          table, "",
          "Scoring is a keyword or JSON check. Read the responses in the CSV before quoting any result.", ""]
    md_path = out_dir / f"run-{stamp}.md"
    md_path.write_text("\n".join(md))
    print()
    print(table)
    print()
    print(f"Saved {csv_path}")
    print(f"Saved {md_path}")


if __name__ == "__main__":
    main()
