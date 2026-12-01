import SwiftUI
import PromptBoardKit

struct RunSaveBackSheet: View {
    @Bindable var model: QuickInsertModel
    let run: Run

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.saveBackAsNew {
                TextField("New chain title", text: $model.newChainTitle)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.07)))
            } else {
                ForEach(Array(model.saveBackDiff(for: run).enumerated()), id: \.offset) { _, line in
                    diffRow(line)
                }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { model.cancelSaveBack() }
                Button(model.saveBackAsNew ? "Save as new chain" : "Save back") { model.confirmSaveBack() }
                    .disabled(model.saveBackAsNew && model.newChainTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
            if let error = model.runActionError {
                Text(error).font(.system(size: 10)).foregroundStyle(RunColors.failed)
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    @ViewBuilder
    private func diffRow(_ line: RunSaveBack.DiffLine) -> some View {
        switch line {
        case .same(let text): label("circle", text, .secondary, lineLimit: 1)
        case .added(let text): label("plus", text, .green, lineLimit: nil)
        case .removed(let text): label("minus", text, RunColors.failed, lineLimit: nil)
        }
    }

    private func label(_ symbol: String, _ text: String, _ color: Color, lineLimit: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).frame(width: 12)
            Text(text).font(.system(size: 11)).lineLimit(lineLimit).fixedSize(horizontal: false, vertical: lineLimit == nil)
        }
        .foregroundStyle(color)
    }
}
