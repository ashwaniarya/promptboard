import SwiftUI
import PromptBoardKit

struct RunsTabView: View {
    @Bindable var model: QuickInsertModel
    static let notePlaceholder = "note (optional)"
    private let accent = Color(red: 0.49, green: 0.51, blue: 1.0)

    var body: some View {
        let runs = model.runStore.runs
        if runs.isEmpty {
            Text("No runs yet")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
        } else {
            VStack(spacing: 2) {
                ForEach(runs) { run in
                    row(run)
                    if model.selectedRunID == run.id { actions(run); saveOffer(run) }
                    if model.expandedRunID == run.id { detail(run) }
                }
            }
            .padding(6)
        }
    }

    private func row(_ run: Run) -> some View {
        let selected = model.selectedRunID == run.id
        return HStack(spacing: 10) {
            RunIdentityMark(seat: run.seat, register: run.register, badge: run.badge)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(run.chainTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(URL(fileURLWithPath: run.folder).lastPathComponent)
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let note = RunPresentation.lastNote(run) {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            RunShapeView(shape: RunPresentation.shape(for: run), color: run.seat.color, size: 14)
        }
        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.82))
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? accent.opacity(0.20) : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedRunID = run.id
            model.toggleExpandedRun()
        }
    }

    private static let symbols: [RunAction: (symbol: String, help: String)] = [
        .continueRun: ("play.fill", "Continue (⏎)"),
        .retry: ("arrow.clockwise", "Retry (⏎)"),
        .skip: ("forward.end.fill", "Skip (⌘K)"),
        .end: ("stop.fill", "End run (⌘.)"),
    ]

    @ViewBuilder
    private func actions(_ run: Run) -> some View {
        let available = RunPresentation.actions(for: run)
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if available.contains(.continueRun) {
                        TextField(Self.notePlaceholder, text: $model.continueNote)
                            .textFieldStyle(.plain).font(.system(size: 12))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.07)))
                    }
                    Spacer(minLength: 0)
                    ForEach(available, id: \.self) { action in
                        if let entry = Self.symbols[action] {
                            iconButton(entry.symbol, help: entry.help) { model.performRunAction(action) }
                        }
                    }
                }
                if model.confirmingEndRunID == run.id {
                    Text("End this run? ⏎ confirms · esc cancels")
                        .font(.system(size: 10)).foregroundStyle(RunColors.failed)
                }
                if let error = model.runActionError {
                    Text(error).font(.system(size: 10)).foregroundStyle(RunColors.failed)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private func saveOffer(_ run: Run) -> some View {
        if model.saveBackRunID == run.id {
            RunSaveBackSheet(model: model, run: run)
        } else if model.showsSaveOffer(run) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                if model.canSaveBack(run) {
                    Button("Save back to chain...") { model.beginSaveBack(runID: run.id, asNew: false) }
                }
                Button("Save as new chain...") { model.beginSaveBack(runID: run.id, asNew: true) }
                Button("Dismiss") { model.dismissSaveOffer(runID: run.id) }
            }
            .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(accent)
            .padding(.horizontal, 12).padding(.bottom, 4)
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .help(help)
        .accessibilityLabel(help)
    }

    private func detail(_ run: Run) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ChainProgressBar(progress: ChainProgressView(runSteps: run.steps), accent: run.seat.color)
            ForEach(run.steps, id: \.index) { step in
                stepRow(step, in: run)
            }
            if run.isLive {
                TextField("add a step", text: $model.newStepText)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.07)))
                    .onSubmit { model.addRunStep(text: model.newStepText) }
            }
            if model.editingStep?.runID == run.id, let error = model.runActionError {
                HStack(spacing: 6) {
                    Text(error).font(.system(size: 10)).foregroundStyle(RunColors.failed)
                    iconButton("arrow.clockwise", help: "Reload step") { model.reloadEditedStep() }
                }
            }
            if let output = run.steps.last(where: { $0.output != nil })?.output {
                ScrollView {
                    Text(output).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.35)))
            }
            let links = run.steps.flatMap(\.links)
            if !links.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                        HStack(spacing: 6) {
                            Text(link).font(.system(size: 10, design: .monospaced)).foregroundStyle(accent).lineLimit(1)
                            if RunPresentation.linkAction(link) != .refuse {
                                iconButton("arrow.up.right.square", help: "Open link") { model.openLink(link) }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    @ViewBuilder
    private func stepRow(_ step: Run.Step, in run: Run) -> some View {
        if model.editingStep?.runID == run.id, model.editingStep?.index == step.index {
            RunStepEditor(model: model)
        } else {
            plainStepRow(step, in: run)
        }
    }

    private func plainStepRow(_ step: Run.Step, in run: Run) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RunShapeView(shape: RunPresentation.shape(for: step), color: run.seat.color)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
                    .font(.system(size: 12)).lineLimit(1)
                if let note = step.note {
                    Text(note).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if run.isLive {
                if model.isLocked(step) {
                    Button("Edit anyway") { model.beginEditStep(runID: run.id, index: step.index) }
                        .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary)
                        .help("This step already ran or is running; the agent re-reads it on its next report")
                } else if step.status == .pending {
                    iconButton("pencil", help: "Edit step") { model.beginEditStep(runID: run.id, index: step.index) }
                }
            }
        }
    }
}
