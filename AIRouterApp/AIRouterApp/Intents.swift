import AppIntents

/// Routes a question about the benefits plan and answers it. Same as the MCP server's route_question.
struct AskBenefitsQuestion: AppIntent {
    static var title: LocalizedStringResource { "Ask a Benefits Question" }
    static var description: IntentDescription {
        IntentDescription("Answers a question about the benefits plan with the on-device Apple model, Private Cloud Compute or Azure OpenAI, chosen per question, and says why.")
    }

    @Parameter(title: "Question", requestValueDialog: "What do you want to know about the benefits plan?")
    var question: String

    @Parameter(title: "Offline", description: "Use only the on-device model.", default: false)
    var offline: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Ask \(\.$question)") { \.$offline }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let record = try await RouterService.ask(question, offline: offline)
        return .result(value: RouterService.summary(record), dialog: "\(RouterService.spoken(record))")
    }
}

/// Shows which model the router would use and why, without calling any model. Same as explain_route.
struct ExplainRoute: AppIntent {
    static var title: LocalizedStringResource { "Explain a Route" }
    static var description: IntentDescription {
        IntentDescription("Shows which model the router would use for a question and why, without calling any model.")
    }

    @Parameter(title: "Question", requestValueDialog: "Which question should I route?")
    var question: String

    @Parameter(title: "Offline", description: "Treat the Mac as offline.", default: false)
    var offline: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Explain the route for \(\.$question)") { \.$offline }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await RouterService.explain(question, offline: offline)
        return .result(value: text, dialog: "\(text)")
    }
}

/// Puts both intents in Shortcuts, Spotlight and Siri without any setup.
struct AIRouterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskBenefitsQuestion(),
                    phrases: ["Ask \(.applicationName) a benefits question",
                              "Ask \(.applicationName) about my benefits"],
                    shortTitle: "Ask a Benefits Question",
                    systemImageName: "questionmark.bubble")
        AppShortcut(intent: ExplainRoute(),
                    phrases: ["Explain a route in \(.applicationName)"],
                    shortTitle: "Explain a Route",
                    systemImageName: "arrow.triangle.branch")
    }
}
