import Foundation
import Testing
@testable import PromptBoardKit

struct ChainRepeatTests {
    private func makeRepository() throws -> LibraryRepository {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ChainRepeatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return LibraryRepository(directoryURL: directory, syncTargets: .temporary())
    }

    @Test func repeatLineRoundTrips() {
        let steps: [Chain.Step] = [.custom(text: "lint"), .linked(promptID: UUID())]
        let rendered = ChainBody.render(steps, repeatMax: [0: 3])
        #expect(rendered.contains("```\nlint\n```\nrepeat: 3"))
        #expect(ChainBody.parseRepeatMax(rendered) == [0: 3])
    }

    @Test func oldReaderIgnoresRepeatLine() {
        let steps: [Chain.Step] = [.custom(text: "lint"), .linked(promptID: UUID())]
        #expect(ChainBody.parse(ChainBody.render(steps, repeatMax: [0: 3])) == steps)
    }

    @Test func repeatInsideFenceIsText() {
        let steps: [Chain.Step] = [.custom(text: "repeat: 9")]
        let rendered = ChainBody.render(steps)
        #expect(ChainBody.parseRepeatMax(rendered) == [:])
        #expect(ChainBody.parse(rendered) == steps)
    }

    @Test func oldBodyHasNoRepeat() {
        let body = ChainBody.render([.custom(text: "a"), .linked(promptID: UUID())])
        #expect(ChainBody.parseRepeatMax(body) == [:])
    }

    @Test func badRepeatLinesAreSkipped() {
        let id = UUID()
        let body = "repeat: 4\n- @\(id.uuidString)\nrepeat: lots\n- @not-a-uuid\nrepeat: 2"
        #expect(ChainBody.parseRepeatMax(body) == [0: 2])
    }

    @Test func chainJSONWithoutRepeatDecodes() throws {
        let chain = Chain(title: "ship", steps: [.custom(text: "a")], repeatMax: [0: 3])
        let data = try CanonicalJSON.makeEncoder().encode(chain)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "repeatMax")
        let stripped = try JSONSerialization.data(withJSONObject: object)
        let decoded = try CanonicalJSON.makeDecoder().decode(Chain.self, from: stripped)
        #expect(decoded.repeatMax == [:])
        #expect(decoded.title == "ship")
    }

    @Test func updateChainNilKeepsRepeat() throws {
        let repository = try makeRepository()
        let chain = try repository.addChain(title: "ship", steps: [.custom(text: "a"), .custom(text: "b")], repeatMax: [1: 4])
        try repository.updateChain(id: chain.id, title: "ship", steps: [.custom(text: "a"), .custom(text: "c")])
        let reloaded = try #require(try repository.load().items.compactMap { item -> Chain? in
            if case .chain(let loaded) = item, loaded.id == chain.id { loaded } else { nil }
        }.first)
        #expect(reloaded.repeatMax == [1: 4])
    }

    @Test func draftMoveRemapsRepeat() {
        let chain = Chain(
            title: "t", steps: [.custom(text: "a"), .custom(text: "b"), .custom(text: "c")], repeatMax: [0: 3]
        )
        var draft = ChainDraft(chain: chain)
        draft.selectStep(0)
        draft.moveSelectedStep(by: 1)
        #expect(draft.repeatMax == [1: 3])
        draft.removeSelectedStep()
        #expect(draft.repeatMax == [:])
    }

    @Test func draftRepeatBelowTwoClears() {
        var draft = ChainDraft(chain: Chain(title: "t", steps: [.custom(text: "a")]))
        draft.setRepeatMax(3, at: 0)
        draft.setRepeatMax(1, at: 0)
        #expect(draft.repeatMax == [:])
        draft.setRepeatMax(150, at: 0)
        #expect(draft.repeatMax == [0: 99])
    }
}
