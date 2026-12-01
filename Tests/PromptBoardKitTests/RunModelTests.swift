import Foundation
import Testing
@testable import PromptBoardKit

struct RunModelTests {
    private func makeRun(ordinal: Int = 1, seatShare: Int = 1, status: Run.Status = .running) -> Run {
        let now = Date(timeIntervalSince1970: 1_000)
        return Run(
            id: UUID(), chainId: UUID(), chainTitle: "ship", folder: "/tmp/p", repoRoot: "/tmp/p",
            seat: .center, seatShare: seatShare, register: .high, ordinal: ordinal,
            status: status, startedAt: now, lastAgentCallAt: now,
            steps: [Run.Step(index: 0, text: "a", origin: .chain, now: now)]
        )
    }

    @Test func runJSONUsesSpecValues() throws {
        let run = makeRun(status: .needsYou)
        let data = try CanonicalJSON.makeEncoder().encode(run)
        let json = try #require(String(data: data, encoding: .utf8)).replacingOccurrences(of: " : ", with: ":")
        #expect(json.contains("\"seat\":\"C\""))
        #expect(json.contains("\"register\":\"high\""))
        #expect(json.contains("\"status\":\"needs_you\""))
        #expect(json.contains("\"origin\":\"chain\""))
        #expect(!json.contains("\"endedAt\":\"") )
        #expect(try CanonicalJSON.makeDecoder().decode(Run.self, from: data) == run)
    }

    @Test func stepWithoutIDDecodesWithStableID() throws {
        let data = try CanonicalJSON.makeEncoder().encode(makeRun())
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var steps = try #require(object["steps"] as? [[String: Any]])
        steps[0]["id"] = nil
        object["steps"] = steps
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let first = try CanonicalJSON.makeDecoder().decode(Run.self, from: legacy)
        let second = try CanonicalJSON.makeDecoder().decode(Run.self, from: legacy)
        #expect(first.steps[0].id == second.steps[0].id)
    }

    @Test func optionalArgumentRejectsWrongType() throws {
        let arguments: [String: Any] = ["note": "ok", "output": 7, "links": ["/a", 3], "empty": NSNull()]
        #expect(try RunReport.optionalArgument("note", in: arguments, as: String.self, expected: "a string") == "ok")
        #expect(try RunReport.optionalArgument("missing", in: arguments, as: String.self, expected: "a string") == nil)
        #expect(try RunReport.optionalArgument("empty", in: arguments, as: String.self, expected: "a string") == nil)
        #expect(throws: RunError.invalidParams("output must be a string")) {
            try RunReport.optionalArgument("output", in: arguments, as: String.self, expected: "a string")
        }
        #expect(throws: RunError.invalidParams("links must be a list of strings")) {
            try RunReport.optionalArgument("links", in: arguments, as: [String].self, expected: "a list of strings")
        }
    }

    @Test func noteRules() throws {
        #expect(throws: RunError.invalidParams("mark_step requires note")) { try RunReport.validatedNote(nil) }
        #expect(throws: RunError.invalidParams("mark_step requires note")) { try RunReport.validatedNote("  ") }
        #expect(throws: RunError.invalidParams("note too long (max 140)")) {
            try RunReport.validatedNote(String(repeating: "a", count: 141))
        }
        let exact = String(repeating: "a", count: 140)
        #expect(try RunReport.validatedNote(exact) == exact)
    }

    @Test func outputKeepsLast4KB() {
        let kept = RunReport.keptOutput(String(repeating: "a", count: 5000))
        #expect(kept?.utf8.count == 4096)
        #expect(kept?.hasSuffix("a") == true)
        #expect(RunReport.keptOutput(nil) == nil)
    }

    @Test func outputNeverSplitsScalar() throws {
        let kept = try #require(RunReport.keptOutput("x" + String(repeating: "é", count: 3000)))
        #expect(!kept.contains("\u{FFFD}"))
        #expect(kept.utf8.count <= 4096)
        #expect(kept.hasSuffix("é"))
    }

    @Test func outputCutInsideScalarDropsThePartialBytes() throws {
        let kept = try #require(RunReport.keptOutput(String(repeating: "é", count: 3000) + "a🙂"))
        #expect(!kept.contains("\u{FFFD}"))
        #expect(kept.utf8.count == 4095)
        #expect(kept.hasSuffix("éa🙂"))
    }

    @Test func badgeRules() {
        #expect(makeRun(ordinal: 2).badge == nil)
        #expect(makeRun(ordinal: 3).badge == 3)
        #expect(makeRun(ordinal: 1, seatShare: 2).badge == 2)
    }
}
