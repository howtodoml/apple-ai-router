import SwiftUI

struct ContentView: View {
    @AppStorage(RouterService.projectPathKey) private var projectPath = RouterService.defaultProjectPath
    @State private var question = "Is a dental crown covered?"
    @State private var offline = false
    @State private var output = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Question", text: $question, axis: .vertical)
                .lineLimit(1...4)
                .onSubmit { run(ask: true) }
            HStack {
                Toggle("Offline (on-device only)", isOn: $offline)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Explain") { run(ask: false) }.disabled(busy)
                Button("Ask") { run(ask: true) }.disabled(busy).keyboardShortcut(.defaultAction)
            }
            ScrollView {
                Text(output)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 200)
            Divider()
            TextField("Project folder", text: $projectPath)
            Text(verbatim: "PCC needs fm serve --socket \(RouterService.socketPath) running in the Terminal app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(minWidth: 560, minHeight: 420)
    }

    private func run(ask: Bool) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        busy = true
        output = ""
        Task {
            do {
                output = ask
                    ? RouterService.summary(try await RouterService.ask(q, offline: offline))
                    : try await RouterService.explain(q, offline: offline)
            } catch let error as RouterAppError {
                output = error.message
            } catch {
                output = "\(error)"
            }
            busy = false
        }
    }
}

#Preview {
    ContentView()
}
