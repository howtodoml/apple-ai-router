# apple-ai-router

Where should an AI request run: on the device, on Apple's Private Cloud Compute, or on a third-party cloud model?

This project measures that choice on real hardware. It sends the same questions to each option and records accuracy, latency and token use. Then it turns the results into a router that picks a target per request and logs why.

The results are written up in [Local First, Cloud Second, Measured](https://medium.com/@howtodoml/local-first-cloud-second-measured-b9547964e656) on Medium. The full findings are in [docs/FINDINGS.md](docs/FINDINGS.md).

## Targets

| Name | What it is | How it is reached |
|---|---|---|
| `system` | Apple Foundation Model, on-device | `fm serve` socket |
| `pcc` | Apple Foundation Model on Private Cloud Compute | `fm serve` socket |
| `azure` | Azure OpenAI deployment (optional) | Azure OpenAI REST API |
| `mlx` | A local open-weight model served with MLX (optional) | `mlx_lm.server` |

## Requirements

- Apple silicon Mac on macOS 27 or later, with Apple Intelligence turned on
- The `fm` license accepted once with `sudo fm license`
- Python 3.9 or later
- Run anything that uses `pcc` from the Terminal app

## Benchmark

The test document is a fictional benefits plan in `bench/corpus/`. The twelve questions in `bench/questions.json` cover simple lookups, multi-fact answers, reasoning, questions the document can't answer, and JSON extraction.

Start the Apple model server in one Terminal window:

    fm serve --socket /tmp/fm.sock

Run the benchmark in a second Terminal window:

    python3 -m venv .venv
    .venv/bin/pip install -r requirements.txt
    .venv/bin/python bench/run_bench.py --targets system,pcc

Optional targets are configured in `.env.local` (copy `.env.example`). Add them with `--targets system,pcc,azure,mlx`.

Each run writes `results/run-<timestamp>.csv` with every response, and `results/run-<timestamp>.md` with a summary table. Scoring is a keyword or JSON check, so read the responses before quoting a result.

## Router

`router/` turns the findings into a Swift router that picks a target per question and logs why. It runs as a command-line tool, as an MCP server, and through App Intents in Shortcuts, Siri and Spotlight via the `AIRouterApp` Xcode project. See [router/README.md](router/README.md).
