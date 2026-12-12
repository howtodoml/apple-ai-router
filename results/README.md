# Results

These are the runs behind the numbers in [docs/FINDINGS.md](../docs/FINDINGS.md). File names carry the run's start time in America/Toronto. Each `.csv` holds every response in full, and each `.md` is the summary table the script wrote.

| File | What it backs in FINDINGS.md |
|---|---|
| `run-20261211-140637` | On-device and Private Cloud Compute rows (33/36 and 30/36, 6 guardrail blocks) |
| `run-20261211-142149` | GPT-4o on Azure OpenAI row (33/36) |
| `run-20261211-143923` | Qwen2.5 3B on MLX row, with a unique ID per request so the prompt cache isn't reused (30/36, median 1.40 s) |
| `run-20261211-143227` | The first MLX run, with the prompt cache reused (median 0.34 s, first call 3.28 s), described under Cautions |
| `route-20261211-145402` | Router results (33/36, 3 flagged, all 36 answered on-device). The `.jsonl` has each answer and the reason for its route |

Earlier setup and smoke-test runs aren't included. Scoring is a keyword or JSON check, so read the responses before quoting a result.
