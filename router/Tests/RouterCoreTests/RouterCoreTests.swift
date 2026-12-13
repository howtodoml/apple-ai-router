import Foundation
import Testing
@testable import RouterCore

@Suite struct PolicyTests {
    /// ~/apple-ai-router, found from this file's location.
    let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    var questions: [BenchItem] {
        get throws {
            try JSONDecoder().decode([BenchItem].self,
                                     from: Data(contentsOf: project.appendingPathComponent("bench/questions.json")))
        }
    }

    let short = String(repeating: "x", count: 2_400)   // ~600 tokens, like the benefits plan
    let long = String(repeating: "x", count: 40_000)   // ~10,000 tokens, too big for on-device

    func allUp(online: Bool = true, azure: Bool = true) -> Conditions {
        Conditions(online: online, onDeviceAvailable: true, pccAvailable: true, azureConfigured: azure)
    }

    @Test func testOnlyQ08IsConditional() throws {
        let conditional = try questions.filter { Policy.features(question: $0.question, document: "").isConditional }
        #expect(conditional.map(\.id) == ["q08"])
    }

    @Test func testHealthWordingInTheTwoQuestionsPCCRefused() throws {
        let byID = Dictionary(uniqueKeysWithValues: try questions.map { ($0.id, $0.question) })
        #expect(Policy.features(question: byID["q02"]!, document: "").isHealth)
        #expect(Policy.features(question: byID["q08"]!, document: "").isHealth)
        #expect(!Policy.features(question: byID["q01"]!, document: "").isHealth)
    }

    @Test func testShortHealthQuestionStaysOnDeviceAndSkipsPCC() {
        let f = Policy.features(question: "What percentage of generic drug costs does the plan reimburse?", document: short)
        let d = Policy.decide(f, allUp())
        #expect(d.primary == .onDevice)
        #expect(d.fallbacks == [.azure])
        #expect(d.secondOpinion == nil)
    }

    @Test func testShortPlainQuestionFallsBackToPCCThenAzure() {
        let f = Policy.features(question: "How long must a full-time employee work before benefits start?", document: short)
        let d = Policy.decide(f, allUp())
        #expect(d.primary == .onDevice)
        #expect(d.fallbacks == [.pcc, .azure])
    }

    @Test func testLongPlainDocumentGoesToPCC() {
        let f = Policy.features(question: "When do claims have to be submitted?", document: long)
        #expect(Policy.decide(f, allUp()).primary == .pcc)
    }

    @Test func testLongHealthDocumentGoesToAzureNotPCC() {
        let f = Policy.features(question: "Is a dental crown covered?", document: long)
        let d = Policy.decide(f, allUp())
        #expect(d.primary == .azure)
        #expect(!d.fallbacks.contains(.pcc))
    }

    @Test func testOfflineMeansOnDeviceOnly() {
        let f = Policy.features(question: "Is a dental crown covered?", document: long)
        let d = Policy.decide(f, allUp(online: false))
        #expect(d.primary == .onDevice)
        #expect(d.fallbacks == [])
    }

    @Test func testConditionalGetsAzureSecondOpinion() {
        let q = "I had a crown done 8 months after I enrolled. How much does the plan cover?"
        let d = Policy.decide(Policy.features(question: q, document: short), allUp())
        #expect(d.primary == .onDevice)
        #expect(d.secondOpinion == .azure)
        #expect(!d.flagWithoutCheck)
    }

    @Test func testRouteLineNamesFallbacksAndSecondOpinion() {
        let d = Decision(primary: .pcc, fallbacks: [.onDevice, .azure], secondOpinion: .azure,
                         flagWithoutCheck: false, reasons: [])
        #expect(d.routeLine == "pcc, then on-device, azure; second opinion from azure")
        let alone = Decision(primary: .onDevice, fallbacks: [], secondOpinion: nil,
                             flagWithoutCheck: false, reasons: [])
        #expect(alone.routeLine == "on-device")
    }

    @Test func testConditionalWithoutAzureIsFlagged() {
        let q = "I had a crown done 8 months after I enrolled. How much does the plan cover?"
        let d = Policy.decide(Policy.features(question: q, document: short), allUp(azure: false))
        #expect(d.secondOpinion == nil)
        #expect(d.flagWithoutCheck)
    }
}

@Suite struct AgreementTests {
    // Real q08 answers from the benchmark runs on 11 December 2026.
    let onDevice = "The plan covers 50% of major services such as crowns after 12 months of enrollment."
    let azure = "Not in the document."
    let mlx = "The plan covers major services like crowns at 50% after 12 months of enrollment. Since 8 months have passed, the plan covers the service at 50% of the cost."

    @Test func testOnDeviceAndAzureDisagreeOnQ08() {
        #expect(!Agreement.agree(onDevice, azure))
    }

    @Test func testOnDeviceAndMLXWouldWronglyAgreeOnQ08() {
        // Both carry only "50%", which is why MLX isn't used as the second opinion.
        #expect(Agreement.agree(onDevice, mlx))
    }

    @Test func testWordingDoesNotMatterWhenFactsMatch() {
        #expect(Agreement.agree("Generic drugs are reimbursed at 90%.", "90%"))
        #expect(Agreement.agree("Up to $2,500 per child.", "The lifetime maximum is $2500."))
    }

    @Test func testNotCoveredDiffersFromAPercentage() {
        #expect(!Agreement.agree("A crown at 8 months isn't covered yet.", "It's covered at 50%."))
    }
}

@Suite struct ScoringTests {
    @Test func testJSONExtraction() {
        let item = BenchItem(id: "q12", task: "extraction", question: "", expect_all: nil,
                             expect_json: ["claim_deadline_months": 12, "electronic_claim_days": 5,
                                           "paper_claim_days": 15, "life_insurance_conversion_days": 31])
        let reply = #"{ "claim_deadline_months": 12, "electronic_claim_days": 5, "paper_claim_days": 15, "life_insurance_conversion_days": 31 }"#
        #expect(Scoring.passed(item, reply))
        #expect(!Scoring.passed(item, reply.replacingOccurrences(of: "31", with: "30")))
    }

    @Test func testKeywordGroups() {
        let item = BenchItem(id: "q02", task: "lookup", question: "", expect_all: [["90%", "90 percent"]], expect_json: nil)
        #expect(Scoring.passed(item, "The plan reimburses generic drugs at 90%."))
        #expect(!Scoring.passed(item, "The plan reimburses generic drugs at 80%."))
    }
}
