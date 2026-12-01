import Foundation

public enum RunSaveBack {
    public enum DiffLine: Equatable, Sendable { case same(String), added(String), removed(String) }

    public static func chainSteps(from run: Run) -> (steps: [Chain.Step], repeatMax: [Int: Int]) {
        var repeatMax: [Int: Int] = [:]
        let steps = run.steps.enumerated().map { index, step -> Chain.Step in
            if let limit = step.repeatMax { repeatMax[index] = limit }
            if let promptID = step.promptID, !step.textEdited { return .linked(promptID: promptID) }
            return .custom(text: step.text)
        }
        return (steps, repeatMax)
    }

    public static func differs(_ run: Run, from chain: Chain) -> Bool {
        let saved = chainSteps(from: run)
        return saved.steps != chain.steps || saved.repeatMax != chain.repeatMax
    }

    public static func diffLines(_ run: Run, against chain: Chain, prompts: [Prompt]) -> [DiffLine] {
        let titles = Dictionary(prompts.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        func label(_ step: Chain.Step) -> String {
            switch step {
            case .linked(let promptID): titles[promptID] ?? "missing"
            case .custom(let text): text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            }
        }
        let old = chain.steps.map(label)
        let new = chainSteps(from: run).steps.map(label)

        var common = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                common[i][j] = old[i] == new[j] ? common[i + 1][j + 1] + 1 : max(common[i + 1][j], common[i][j + 1])
            }
        }
        var lines: [DiffLine] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, j < new.count, old[i] == new[j] {
                lines.append(.same(old[i])); i += 1; j += 1
            } else if j == new.count || (i < old.count && common[i + 1][j] >= common[i][j + 1]) {
                lines.append(.removed(old[i])); i += 1
            } else {
                lines.append(.added(new[j])); j += 1
            }
        }
        return lines
    }

    public static func canSaveBack(_ run: Run, chains: [Chain]) -> Bool {
        run.status == .ended && chains.contains { $0.id == run.chainId }
    }
}
