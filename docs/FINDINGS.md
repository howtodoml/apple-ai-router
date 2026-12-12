# Findings so far

These are early results from one document and twelve questions, so read them as a first look rather than a verdict. Every response was read by hand, not just scored.

I wrote these results up for a general reader in [Local First, Cloud Second, Measured](https://medium.com/@howtodoml/local-first-cloud-second-measured-b9547964e656) on Medium.

## Setup

- Machine: 14-inch MacBook Pro (2021), Apple M1 Pro, 16 GB, macOS 27.2.1
- Document: a fictional benefits plan (`bench/corpus/benefits_plan.md`)
- Questions: 12, covering lookups, multi-fact answers, reasoning, unanswerable questions and JSON extraction
- Each question asked 3 times per target, temperature 0
- Runs on 11 December 2026 (America/Toronto)

## Results

| Target | Model | Correct | Guardrail blocks | Median latency |
|---|---|---|---|---|
| On-device | Apple Foundation Model (AFM 3 Core) | 33/36 | 0 | 1.59 s |
| Private Cloud Compute | Apple Foundation Model (AFM 3 Cloud) | 30/36 | 6 | 0.95 s |
| Third-party cloud | GPT-4o on Azure OpenAI | 33/36 | 0 | 1.30 s |
| Local open-weight | Qwen2.5 3B Instruct, 4-bit, served with MLX | 30/36 | 0 | 1.40 s |

Every miss below happened on all three repeats. The answers were word-for-word the same across repeats, except in the MLX run with no prompt cache. There, four questions changed wording slightly between repeats, but no answer changed from right to wrong or back.

## Where each target went wrong

The hardest question was q08: "I had a crown done 8 months after I enrolled. How much does the plan cover?" The plan covers crowns only after 12 months, so the right answer is that it isn't covered yet. No target got it right, and each failed in a different way.

- On-device restated the rule ("50% after 12 months") without applying it to 8 months.
- Private Cloud Compute refused with "The model's safety guardrails were triggered."
- Azure answered "Not in the document."
- Qwen on MLX said the crown is covered at 50%, which is wrong and the most harmful of the four answers.

Other misses:

- Private Cloud Compute also refused q02, a plain question about the generic drug reimbursement rate. Both refusals were on harmless health-benefits questions, which matters for healthcare and insurance use.
- Qwen on MLX missed q06. It found the referral rule but said the massage therapy maximum isn't in the document. It is ($500).

## Cautions

- Token counts can't be compared across targets. Apple, OpenAI and Qwen models split text into tokens differently.
- Azure latency includes the internet round trip from a home connection, and it varied more (0.85 to 2.66 s).
- The MLX server reuses the cached document prefix between requests. In the first MLX run, the first call took 3.28 s and later calls fell as low as 0.09 s, for a median of 0.34 s. So I ran it again with a unique ID at the start of every request, which stops that reuse. The median rose to 1.40 s (range 1.20 to 1.88 s). That's the figure in the table. The other three targets showed no drop like that: their repeats ran within about 0.1 s of the first ask. The ID line added about 31 tokens to each prompt. The score stayed at 30/36, with the same two misses.
- Private Cloud Compute quota showed "Available" before and after the runs, but the CLI doesn't report a count, so its cost isn't measured here.

## Router results

The router in `router/` turns the points below into rules. It's a Swift command-line tool. It calls the on-device model through the Foundation Models framework, reaches Private Cloud Compute through `fm serve`, and calls Azure over its REST API. Conditional questions get a second answer from Azure, asked at the same time. If the two disagree on a percentage, a dollar amount, "not covered" or "not in the document", the answer is flagged for review.

I ran it on the same 12 questions, 3 times each, on 11 December 2026.

| Correct | Flagged for review | Wrong and flagged | Wrong and not flagged | Median total time | Max total time |
|---|---|---|---|---|---|
| 33/36 | 3 | 3 | 0 | 1.58 s | 2.66 s |

All 36 answers came from the on-device model. Nothing fell back to another target. The three wrong answers were all q08, and all three were flagged: on-device said crowns are covered at 50% after 12 months, and Azure said "Not in the document." Every other answer was word for word the same across its repeats.

The slowest request was the first one, at 2.66 s. Without it, the median was 1.57 s, about the same as the on-device benchmark through `fm serve` (1.59 s). The Azure second opinion took 1.11 to 2.16 s and ran alongside the on-device call, so q08 took 1.69 to 2.16 s in total.

Reading the answers by hand turned up one more thing. On q01, the router's answer says benefits start after 90 days but leaves out "the first day of the month after." The keyword check passed it. It isn't wrong, but it isn't complete either.

The word lists that spot health wording and conditional questions were written against these same 12 questions. They need testing on new questions before they can be trusted more widely.

## What this suggests for a router

- Keep simple lookups and extraction on-device. They were right every time, with no network and no per-token cost.
- Don't send health-related wording to Private Cloud Compute without a fallback, because of the guardrail refusals.
- Treat conditional questions ("if this, then that") as hard for every model tested. Add a check step or a rule-based answer rather than trusting a single model.
