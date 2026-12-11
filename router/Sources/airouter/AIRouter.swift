import Foundation
import RouterCore
import Backends

/// airouter: send each question to on-device, PCC or Azure, and log why.
///
///   airouter explain "question"            show the route without calling any model
///   airouter ask "question"                route one question and print the answer
///   airouter bench [--repeats N]           route all of bench/questions.json and score it
///
/// Options: --document PATH, --questions PATH, --socket PATH, --env PATH,
///          --offline, --context TOKENS, --max-tokens N, --only q01,q02
@main
struct AIRouter {
    static func main() async {
        do {
            try await run(Options(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("airouter: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run(_ o: Options) async throws {
        let root = o.projectRoot
        let router = try await RouterFactory.make(
            documentURL: o.documentURL(root), envURL: o.envURL(root), socket: o.socket,
            offline: o.offline, contextTokens: o.contextTokens, maxTokens: o.maxTokens)
        let conditions = router.conditions
        let document = router.document

        print("Conditions: online=\(conditions.online) on-device=\(conditions.onDeviceAvailable) " +
              "pcc=\(conditions.pccAvailable) azure=\(conditions.azureConfigured) " +
              "on-device context=\(conditions.onDeviceContextTokens) tokens")
        if !conditions.onDeviceAvailable { print("On-device model: \(OnDeviceBackend.availabilityDescription)") }

        switch o.command {
        case "explain":
            let q = try o.requireQuestion()
            let f = Policy.features(question: q, document: document, instructions: benchInstructions)
            printDecision(Policy.decide(f, conditions), f)
        case "ask":
            let q = try o.requireQuestion()
            let log = try RouteLog(directory: root.appendingPathComponent("results"), stamp: "ask-" + Clock.stamp())
            let record = await router.route(id: nil, question: q)
            try log.append(record)
            printDecision(record.decision, record.features)
            printRecord(record)
            print("Logged to \(log.path)")
        case "bench":
            try await bench(o, root: root, router: router)
        default:
            print(Options.usage)
        }
    }

    static func bench(_ o: Options, root: URL, router: Router) async throws {
        var items = try JSONDecoder().decode([BenchItem].self, from: Data(contentsOf: o.questionsURL(root)))
        if !o.only.isEmpty { items = items.filter { o.only.contains($0.id) } }
        let stamp = Clock.stamp()
        let log = try RouteLog(directory: root.appendingPathComponent("results"), stamp: stamp)
        var records: [RouteRecord] = []
        for item in items {
            for _ in 0..<o.repeats {
                var r = await router.route(id: item.id, question: item.question)
                r.passed = r.answer.map { Scoring.passed(item, $0) } ?? false
                try log.append(r)
                records.append(r)
                let tried = r.attempts.map { "\($0.target.rawValue):\($0.outcome)" }.joined(separator: " ")
                let by = (r.answeredBy?.rawValue ?? "none").padding(toLength: 9, withPad: " ", startingAt: 0)
                let ok = (r.passed == true ? "yes" : "no").padding(toLength: 4, withPad: " ", startingAt: 0)
                let flag = r.flaggedForReview ? "FLAGGED  " : ""
                print("\(item.id)  \(by) \(ok) \(seconds(r.totalSeconds))s  \(flag)\(tried)")
            }
        }
        let md = BenchSummary.markdown(records, stamp: stamp, repeats: o.repeats, questions: items.count)
        let mdURL = root.appendingPathComponent("results/route-\(stamp).md")
        try md.write(to: mdURL, atomically: true, encoding: .utf8)
        print("\n" + md)
        print("Saved \(log.path)")
        print("Saved \(mdURL.path)")
    }

    static func printDecision(_ d: Decision, _ f: Features) {
        print("Route: \(d.primary.rawValue)" +
              (d.fallbacks.isEmpty ? "" : ", then " + d.fallbacks.map(\.rawValue).joined(separator: ", ")) +
              (d.secondOpinion.map { "; second opinion from \($0.rawValue)" } ?? ""))
        for reason in d.reasons { print("  - \(reason)") }
    }

    static func printRecord(_ r: RouteRecord) {
        for a in r.attempts {
            print("  \(a.role) \(a.target.rawValue) \(seconds(a.latencySeconds))s \(a.outcome)")
        }
        print("Answer (\(r.answeredBy?.rawValue ?? "none")): \(r.answer ?? "-")")
        if let second = r.attempts.first(where: { $0.role == "second-opinion" }) {
            print("Second opinion (\(second.target.rawValue)): \(second.answer ?? second.outcome)")
        }
        if r.flaggedForReview { print("FLAGGED FOR REVIEW: the answers disagree, or no check was possible.") }
        print("Total: \(seconds(r.totalSeconds))s")
    }
}

func seconds(_ value: Double) -> String { String(format: "%.2f", value) }

enum BenchSummary {
    static func markdown(_ records: [RouteRecord], stamp: String, repeats: Int, questions: Int) -> String {
        let passed = records.filter { $0.passed == true }.count
        let flagged = records.filter(\.flaggedForReview)
        let caught = flagged.filter { $0.passed != true }.count
        let missed = records.filter { $0.passed != true && !$0.flaggedForReview }.count
        let times = records.map(\.totalSeconds).sorted()
        let median = times.isEmpty ? 0 : (times.count % 2 == 1 ? times[times.count / 2]
                                          : (times[times.count / 2 - 1] + times[times.count / 2]) / 2)
        var byTarget: [String: Int] = [:]
        for r in records { byTarget[r.answeredBy?.rawValue ?? "none", default: 0] += 1 }
        var fallbacks = 0
        for r in records where r.attempts.contains(where: { $0.role == "fallback" }) { fallbacks += 1 }
        return """
        # Router run \(stamp) (America/Toronto)

        Questions: \(questions), asked \(repeats) time(s) each.

        | Passed | Flagged for review | Wrong and flagged | Wrong and not flagged | Fell back | Median total time (s) | Max total time (s) |
        |---|---|---|---|---|---|---|
        | \(passed)/\(records.count) | \(flagged.count) | \(caught) | \(missed) | \(fallbacks) | \(seconds(median)) | \(seconds(times.last ?? 0)) |

        Answered by: \(byTarget.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")).

        Scoring is the same keyword or JSON check as bench/run_bench.py. Read the answers in the JSONL log before quoting any result.

        """
    }
}

struct Options {
    var command = "help"
    var positional: [String] = []
    var document: String?
    var questions: String?
    var socket = ProcessInfo.processInfo.environment["FM_SOCKET"] ?? "/tmp/fm.sock"
    var env: String?
    var offline = false
    var contextTokens = 4096
    var maxTokens = 300
    var repeats = 1
    var only: Set<String> = []

    static let usage = """
    usage: airouter explain|ask "question" [options]
           airouter bench [--repeats N] [--only q01,q02] [options]
    options: --document PATH --questions PATH --socket PATH --env PATH
             --offline --context TOKENS --max-tokens N
    """

    init<S: Sequence>(_ args: S) throws where S.Element == String {
        var it = Array(args).makeIterator()
        func value(_ flag: String) throws -> String {
            guard let v = it.next() else { throw OptionError("\(flag) needs a value") }
            return v
        }
        while let arg = it.next() {
            switch arg {
            case "--document": document = try value(arg)
            case "--questions": questions = try value(arg)
            case "--socket": socket = try value(arg)
            case "--env": env = try value(arg)
            case "--offline": offline = true
            case "--context": contextTokens = Int(try value(arg)) ?? contextTokens
            case "--max-tokens": maxTokens = Int(try value(arg)) ?? maxTokens
            case "--repeats": repeats = max(1, Int(try value(arg)) ?? 1)
            case "--only": only = Set(try value(arg).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            case "-h", "--help": command = "help"; return
            default:
                if arg.hasPrefix("--") { throw OptionError("unknown option \(arg)") }
                if command == "help" && positional.isEmpty && ["explain", "ask", "bench"].contains(arg) { command = arg }
                else { positional.append(arg) }
            }
        }
    }

    func requireQuestion() throws -> String {
        guard !positional.isEmpty else { throw OptionError("give the question in quotes") }
        return positional.joined(separator: " ")
    }

    var projectRoot: URL { ProjectRoot.find() }

    func documentURL(_ root: URL) -> URL {
        document.map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("bench/corpus/benefits_plan.md")
    }
    func questionsURL(_ root: URL) -> URL {
        questions.map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("bench/questions.json")
    }
    func envURL(_ root: URL) -> URL {
        env.map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent(".env.local")
    }
}

struct OptionError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}
