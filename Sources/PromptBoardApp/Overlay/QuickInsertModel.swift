import AppKit
import UniformTypeIdentifiers
import Foundation
import Observation
import PromptBoardKit

// State for the cursor quick-insert popup: the query, the ranked prompt and chain
// results (capped), the keyboard selection, and an open chain's step list.
// Independent of the board's AppState.
@MainActor
@Observable
final class QuickInsertModel {
    private let store: LibraryStore
    let runStore: RunStore
    private let maxResults = 8

    enum Tab: String { case prompts, clipboard, runs }

    var query = "" {
        didSet {
            selectedIndex = 0
            stepList = nil
        }
    }
    var tab = Tab.prompts {
        didSet {
            selectedIndex = 0
            stepList = nil
        }
    }
    var clipboardHistory = ClipboardHistory()
    var selectedIndex = 0
    private(set) var stepList: ChainStepList?
    private(set) var chainDraft: ChainDraft?
    private(set) var chainSaveError: String?
    private(set) var promptDraft: PromptDraft?
    private(set) var promptSaveError: String?
    // chain-state.json is not observable; bumping this redraws rows that read progress.
    private var progressRevision = 0
    var selectedRunID: UUID? {
        didSet {
            confirmingEndRunID = nil
            runActionError = nil
            continueNote = ""
        }
    }
    var expandedRunID: UUID? {
        didSet { editingStep = nil }
    }
    var continueNote = ""
    var confirmingEndRunID: UUID?
    var runActionError: String?

    init(store: LibraryStore, runStore: RunStore) {
        self.store = store
        self.runStore = runStore
    }

    var results: [LibraryEntry] {
        Array(PromptFilter.quickInsertResults(store.items, query: query).prefix(maxResults))
    }

    var clipboardResults: [String] {
        Array(clipboardHistory.matches(query).prefix(maxResults))
    }

    var visibleCount: Int {
        switch tab {
        case .prompts: results.count
        case .clipboard: clipboardResults.count
        case .runs: runStore.runs.count
        }
    }

    // The prompts tab ends with "New chain" and "New prompt" rows past the results.
    private var navigableCount: Int {
        switch tab {
        case .prompts: results.count + 2
        case .clipboard: clipboardResults.count
        case .runs: 0
        }
    }

    var isNewChainRowSelected: Bool { tab == .prompts && stepList == nil && selectedIndex == results.count }

    var isNewPromptRowSelected: Bool { tab == .prompts && stepList == nil && selectedIndex == results.count + 1 }

    var selected: LibraryEntry? {
        guard tab == .prompts else { return nil }
        let current = results
        guard current.indices.contains(selectedIndex) else { return nil }
        return current[selectedIndex]
    }

    var selectedClip: String? {
        guard tab == .clipboard else { return nil }
        let current = clipboardResults
        guard current.indices.contains(selectedIndex) else { return nil }
        return current[selectedIndex]
    }

    func switchTab() {
        switch tab {
        case .prompts: tab = .clipboard
        case .clipboard: tab = LiveRunsFlag.isEnabled ? .runs : .prompts
        case .runs: tab = .prompts
        }
    }

    var selectedRun: Run? { runStore.runs.first { $0.id == selectedRunID } }

    func moveRunSelection(by offset: Int) {
        let runs = runStore.runs
        guard !runs.isEmpty else { return }
        let current = runs.firstIndex { $0.id == selectedRunID }
        selectedRunID = runs[min(max((current ?? (offset > 0 ? -1 : runs.count)) + offset, 0), runs.count - 1)].id
    }

    func primaryRunAction() {
        if confirmingEndRunID != nil { return requestEndSelectedRun() }
        guard let run = selectedRun else { return }
        switch RunPresentation.primaryAction(for: run) {
        case .continueRun: performRunAction(.continueRun)
        case .retry: performRunAction(.retry)
        default: toggleExpandedRun()
        }
    }

    func skipSelectedRun() { performRunAction(.skip) }

    // First call asks for confirmation, second ends the run.
    func requestEndSelectedRun() {
        guard let run = selectedRun, RunPresentation.actions(for: run).contains(.end) else { return }
        guard confirmingEndRunID == run.id else {
            confirmingEndRunID = run.id
            return
        }
        confirmingEndRunID = nil
        runActionError = runStore.end(run.id)
    }

    var editingStep: (runID: UUID, index: Int, version: Int)?
    var editStepText = ""
    var editStepRepeatMax: Int?
    var newStepText = ""

    func isLocked(_ step: Run.Step) -> Bool { step.status == .done || step.status == .running }

    func beginEditStep(runID: UUID, index: Int) {
        guard let step = runStore.runs.first(where: { $0.id == runID })?.steps[safe: index] else { return }
        editingStep = (runID, index, step.version)
        editStepText = step.text
        editStepRepeatMax = step.repeatMax
        runActionError = nil
    }

    func cancelEditStep() { editingStep = nil }

    // A stale version means the agent changed the step meanwhile: keep the editor and surface the error.
    func saveEditedStep(text: String, repeatMax: Int?) {
        guard let editing = editingStep else { return }
        let edit = StepEdit.update(step: editing.index, version: editing.version, text: text, repeatMax: repeatMax)
        runActionError = runStore.editSteps(editing.runID, edits: [edit])
        if runActionError == nil { editingStep = nil }
    }

    func addRunStep(text: String) {
        guard let run = selectedRun, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        runActionError = runStore.editSteps(run.id, edits: [.add(at: nil, text: text, repeatMax: nil)])
        if runActionError == nil { newStepText = "" }
    }

    func reloadEditedStep() {
        runStore.reload()
        if let editing = editingStep { beginEditStep(runID: editing.runID, index: editing.index) }
        runActionError = nil
    }

    var saveBackRunID: UUID?
    var saveBackAsNew = false
    var newChainTitle = ""

    func chain(for run: Run) -> Chain? { store.chains.first { $0.id == run.chainId } }

    func showsSaveOffer(_ run: Run) -> Bool {
        guard run.status == .ended, !run.saveOfferDismissed else { return false }
        return chain(for: run).map { RunSaveBack.differs(run, from: $0) } ?? true
    }

    func canSaveBack(_ run: Run) -> Bool { RunSaveBack.canSaveBack(run, chains: store.chains) }

    func saveBackDiff(for run: Run) -> [RunSaveBack.DiffLine] {
        guard let chain = chain(for: run) else { return [] }
        return RunSaveBack.diffLines(run, against: chain, prompts: store.prompts)
    }

    func beginSaveBack(runID: UUID, asNew: Bool) {
        guard let run = runStore.runs.first(where: { $0.id == runID }) else { return }
        saveBackRunID = runID
        saveBackAsNew = asNew
        newChainTitle = run.chainTitle
        runActionError = nil
    }

    func cancelSaveBack() { saveBackRunID = nil }

    func confirmSaveBack() {
        guard let runID = saveBackRunID else { return }
        if saveBackAsNew {
            if saveAsNewChain(runID: runID, title: newChainTitle) != nil { saveBackRunID = nil }
        } else if saveBack(runID: runID) {
            saveBackRunID = nil
        }
    }

    func saveBack(runID: UUID) -> Bool {
        guard let run = runStore.runs.first(where: { $0.id == runID }), canSaveBack(run), let chain = chain(for: run) else {
            runActionError = "The chain is no longer available."
            return false
        }
        let saved = RunSaveBack.chainSteps(from: run)
        do {
            try store.updateChain(id: chain.id, title: chain.title, steps: saved.steps, repeatMax: saved.repeatMax)
            return true
        } catch {
            runActionError = "Could not save: \(error.localizedDescription)"
            return false
        }
    }

    func saveAsNewChain(runID: UUID, title: String) -> Chain? {
        guard let run = runStore.runs.first(where: { $0.id == runID }) else { return nil }
        let saved = RunSaveBack.chainSteps(from: run)
        guard let chain = store.addChain(title: title, steps: saved.steps, repeatMax: saved.repeatMax) else {
            runActionError = "Could not create the chain."
            return nil
        }
        return chain
    }

    func dismissSaveOffer(runID: UUID) {
        runActionError = runStore.dismissSaveOffer(runID)
    }

    func cancelEndConfirmation() { confirmingEndRunID = nil }

    func performRunAction(_ action: RunAction) {
        guard let run = selectedRun else { return }
        switch action {
        case .continueRun:
            runActionError = runStore.continueRun(run.id, note: continueNote.isEmpty ? nil : continueNote)
            if runActionError == nil { continueNote = "" }
        case .retry: runActionError = runStore.retry(run.id)
        case .skip: runActionError = runStore.skip(run.id)
        case .end: requestEndSelectedRun()
        }
    }

    func openLink(_ link: String) {
        switch RunPresentation.linkAction(link) {
        case .openURL(let url), .openFile(let url): NSWorkspace.shared.open(url)
        case .openInTextEditor(let url):
            guard let editor = NSWorkspace.shared.urlForApplication(toOpen: UTType.plainText) else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return
            }
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        case .reveal(let url): NSWorkspace.shared.activateFileViewerSelecting([url])
        case .refuse: break
        }
    }

    func toggleExpandedRun() {
        guard let selectedRunID else { return }
        expandedRunID = expandedRunID == selectedRunID ? nil : selectedRunID
    }

    func stepList(for chain: Chain) -> ChainStepList {
        _ = progressRevision
        return store.stepList(for: chain)
    }

    func progressView(for chain: Chain) -> ChainProgressView {
        ChainProgressView(stepList: stepList(for: chain))
    }

    func reset() {
        query = ""
        tab = .prompts
        selectedIndex = 0
        selectedRunID = nil
        expandedRunID = nil
        saveBackRunID = nil
        stepList = nil
        chainDraft = nil
        chainSaveError = nil
        promptDraft = nil
        promptSaveError = nil
    }

    func moveDown() {
        if tab == .runs { return moveRunSelection(by: 1) }
        if stepList != nil {
            stepList?.moveDown()
            return
        }
        let count = navigableCount
        guard count > 0 else { return }
        selectedIndex = min(selectedIndex + 1, count - 1)
    }

    func moveUp() {
        if tab == .runs { return moveRunSelection(by: -1) }
        if stepList != nil {
            stepList?.moveUp()
            return
        }
        guard navigableCount > 0 else { return }
        selectedIndex = max(selectedIndex - 1, 0)
    }

    func selectStep(_ index: Int) {
        stepList?.select(index)
    }

    func closeStepList() {
        stepList = nil
    }

    // Returns the text to paste, or nil when the action only changed popup state
    // (restarted a finished chain).
    func activate() -> String? {
        if let stepList {
            switch stepList.activate() {
            case .paste(let text, let nextIndex):
                saveProgress(nextIndex, for: stepList.chain)
                return text
            case .restart:
                restart()
                return nil
            case .nothing:
                return nil
            }
        }
        if tab == .clipboard { return selectedClip }
        if isNewChainRowSelected {
            beginNewChain()
            return nil
        }
        if isNewPromptRowSelected {
            beginNewPrompt()
            return nil
        }
        switch selected {
        case .prompt(let prompt):
            return prompt.content
        case .chain(let chain):
            return pasteNext(for: chain)
        case .skill, nil:
            return nil
        }
    }

    func pasteNext(for chain: Chain) -> String? {
        switch stepList(for: chain).activate() {
        case .paste(let text, let nextIndex):
            saveProgress(nextIndex, for: chain)
            return text
        case .restart:
            saveProgress(0, for: chain)
            return nil
        case .nothing:
            return nil
        }
    }

    func openSteps() -> Bool {
        guard stepList == nil, case .chain(let chain)? = selected else { return false }
        let opened = stepList(for: chain)
        guard !opened.isEmpty else { return false }
        stepList = opened
        return true
    }

    func restart() {
        guard let chain = stepList?.chain else { return }
        do {
            stepList = try store.restartChain(chain)
        } catch {
            NSLog("%@", "PromptBoard: could not reset chain progress: \(error)")
            stepList = stepList(for: chain)
        }
        progressRevision += 1
    }

    func beginNewChain() {
        stepList = nil
        chainSaveError = nil
        chainDraft = ChainDraft(title: query)
    }

    func beginNewPrompt() {
        stepList = nil
        promptSaveError = nil
        promptDraft = PromptDraft(title: query)
    }

    func cancelPromptDraft() {
        promptDraft = nil
        promptSaveError = nil
    }

    // Back to the list with the saved prompt selected; on failure the draft stays open.
    @discardableResult
    func savePromptDraft() -> Bool {
        guard let promptDraft else { return false }
        guard let saved = store.savePrompt(promptDraft) else {
            promptSaveError = "Needs a title and some text."
            return false
        }
        self.promptDraft = nil
        promptSaveError = nil
        query = saved.title
        selectedIndex = results.firstIndex { $0.id == saved.id } ?? 0
        return true
    }

    func updatePromptDraft(_ change: (inout PromptDraft) -> Void) {
        guard promptDraft != nil else { return }
        change(&promptDraft!)
    }

    func beginEditSelected() -> Bool {
        guard stepList == nil else { return false }
        switch selected {
        case .chain(let chain):
            chainSaveError = nil
            chainDraft = ChainDraft(chain: chain)
        case .prompt(let prompt):
            promptSaveError = nil
            promptDraft = PromptDraft(prompt: prompt)
        case .skill, nil:
            return false
        }
        return true
    }

    func cancelChainDraft() {
        chainDraft = nil
        chainSaveError = nil
    }

    // Back to the list with the saved chain selected; on failure the draft stays open.
    @discardableResult
    func saveChainDraft() -> Bool {
        guard let chainDraft else { return false }
        guard chainDraft.canSave else {
            chainSaveError = "Needs a title and no empty custom steps."
            return false
        }
        guard let saved = store.saveChain(chainDraft) else {
            chainSaveError = "Could not save: this chain was moved or deleted on disk."
            return false
        }
        self.chainDraft = nil
        chainSaveError = nil
        query = saved.title
        selectedIndex = results.firstIndex { $0.id == saved.id } ?? 0
        return true
    }

    var pickerRows: [ChainDraft.PickerRow] { chainDraft?.pickerRows(in: store.items) ?? [] }

    func movePicker(by offset: Int) { chainDraft?.movePicker(by: offset, in: store.items) }

    func addPickedStep() { chainDraft?.addPicked(in: store.items) }

    func addTypedCustomStep() {
        guard let typed = chainDraft?.query else { return }
        chainDraft?.addCustom(typed)
    }

    func updateChainDraft(_ change: (inout ChainDraft) -> Void) {
        guard chainDraft != nil else { return }
        change(&chainDraft!)
    }

    func promptTitle(for id: UUID) -> String? {
        store.prompts.first { $0.id == id }?.title
    }

    private func saveProgress(_ index: Int, for chain: Chain) {
        do {
            try store.chainProgress.setIndex(index, for: chain.id)
        } catch {
            NSLog("%@", "PromptBoard: could not save chain progress: \(error)")
        }
        progressRevision += 1
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
