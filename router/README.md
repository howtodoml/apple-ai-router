# airouter

A Swift command-line router that sends each question to the on-device Apple model, Apple's model on Private Cloud Compute (PCC), or an Azure OpenAI deployment. It logs the reason for every choice.

The rules come from the benchmark in `../bench` (see `../docs/FINDINGS.md`):

- On-device is the default. It answered 11 of the 12 benchmark questions correctly on every repeat.
- Questions with health or claims wording don't go to PCC first. PCC refused 2 of the 12 benchmark questions, both harmless benefits questions.
- PCC is used when the prompt is too long for the on-device model. Apple documents a 4-8K token context on-device and 32K on PCC. The default limit here is 4096 tokens; change it with `--context`.
- Azure is the last resort, and the log shows when data left the device.
- Offline, everything stays on-device.
- Conditional questions ("8 months after I enrolled") get a second opinion from Azure, asked in parallel. If the two answers disagree on percentages, dollar amounts, "not covered" or "not in the document", the answer is flagged for review. Every target in the benchmark got this kind of question wrong.

The health and conditional word lists were written against the same 12 questions they're tested on. Treat them as a starting point.

## How each target is reached

- On-device: the Foundation Models framework (`SystemLanguageModel`).
- PCC: `fm serve --socket`. Calling `PrivateCloudComputeLanguageModel` directly needs a managed entitlement from Apple, and the `fm` CLI reaches PCC without one.
- Azure: the REST API, with settings from `../.env.local`.

## Build and run

Needs macOS 27 and Xcode 27. Start `fm serve --socket /tmp/fm.sock` in the Terminal app first, and run the router from the Terminal app too.

    swift build -c release
    swift test
    cd ..
    router/.build/release/airouter explain "Is a dental crown covered?"
    router/.build/release/airouter ask "Is a dental crown covered?"
    router/.build/release/airouter bench --repeats 3

If `swift test` reports that the plugin for `TestingMacros` can't be found after `Package.swift` changes, the cached build plan is stale. Run `swift package clean`, delete `.build`, and build again.

`explain` shows the route without calling any model. `ask` routes one question. `bench` routes every question in `bench/questions.json` and scores it the same way as `bench/run_bench.py`.

Each run writes a JSON Lines log to `results/` with the features, the decision and its reasons, every attempt with its latency, and the answer.

## MCP server

`airouter-mcp` offers the same router to any MCP client over stdio. It has two tools:

- `route_question` answers a question and returns the answer, the target that gave it, the reasons for the route, and whether it's flagged for review.
- `explain_route` returns the route and reasons without calling any model.

Both take `question`, and optionally `document_path` and `offline`. Every `route_question` call is logged to `results/route-mcp-<time>.jsonl`.

The server finds the project folder from its own location, or from `AIROUTER_PROJECT` if that's set. A client config looks like this:

    {
      "mcpServers": {
        "airouter": {
          "command": "/Users/you/apple-ai-router/router/.build/release/airouter-mcp"
        }
      }
    }

Keep `fm serve --socket /tmp/fm.sock` running in the Terminal app so PCC stays reachable.

## App Intents

`../AIRouterApp` is a small macOS app that puts the router in Shortcuts, Siri and Spotlight. It links the `Backends` and `RouterCore` libraries from this package. It has two intents:

- Ask a Benefits Question routes and answers a question. Siri reads a short answer and says where it ran. The full text, with the route and reasons, is the action's output in Shortcuts.
- Explain a Route shows the route and reasons without calling any model.

Both take a question and an Offline switch. The app also has a window with the same two buttons.

The app looks for the project in `AIROUTER_PROJECT`, then in the folder set in its window, then in `~/apple-ai-router`. Every Ask is logged to `results/route-app-<date>.jsonl`.

To build it, open `AIRouterApp/AIRouterApp.xcodeproj` in Xcode 27 and run it once. Two settings matter:

- App Sandbox is off, so the app can reach `/tmp/fm.sock` and read `.env.local`.
- It's signed with an Apple Development certificate. With "Sign to Run Locally", Shortcuts lists the actions but can't run them, and fails with `LinkDaemon.ProcessRegistry.Errors error 0`. On a new Mac, if `security find-identity -v -p codesigning` finds no valid identity after you add the certificate in Xcode, install Apple's WWDR G3 intermediate certificate.

`DEVELOPMENT_TEAM` in the project file is the author's team. Change it to your own.

## Next steps

- New test questions, to check the health and conditional word lists on questions they weren't written against.
