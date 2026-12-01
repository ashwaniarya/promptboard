import SwiftUI
import PromptBoardKit

struct RunStepEditor: View {
    @Bindable var model: QuickInsertModel
    static let textPlaceholder = "step text"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(Self.textPlaceholder, text: $model.editStepText, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 12)).lineLimit(1...4)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.07)))
            HStack(spacing: 8) {
                Menu {
                    Button("Off") { model.editStepRepeatMax = nil }
                    ForEach(2...9, id: \.self) { passes in
                        Button("\(passes) passes") { model.editStepRepeatMax = passes }
                    }
                } label: {
                    Label(model.editStepRepeatMax.map { "x \($0)" } ?? "repeat off", systemImage: "repeat")
                        .font(.system(size: 10))
                }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer(minLength: 0)
                Button { model.cancelEditStep() } label: { Image(systemName: "xmark") }
                    .help("Cancel (esc)").accessibilityLabel("Cancel edit")
                Button { model.saveEditedStep(text: model.editStepText, repeatMax: model.editStepRepeatMax) } label: {
                    Image(systemName: "checkmark")
                }
                .help("Save (⏎)").accessibilityLabel("Save step")
            }
            .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
        }
    }
}
