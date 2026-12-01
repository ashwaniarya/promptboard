import SwiftUI
import PromptBoardKit

struct ChainProgressBar: View {
    let progress: ChainProgressView
    var accent = Color(red: 0.49, green: 0.51, blue: 1.0)

    var body: some View {
        let doneColor = Color.green.opacity(0.85)
        let upcomingColor = Color.white.opacity(0.13)
        Group {
            if progress.usesContinuousBar {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5).fill(upcomingColor)
                        RoundedRectangle(cornerRadius: 1.5).fill(doneColor)
                            .frame(width: geometry.size.width * CGFloat(progress.completedCount) / CGFloat(progress.stepCount))
                    }
                }
                .frame(height: 3)
            } else {
                HStack(spacing: 2) {
                    ForEach(Array(progress.segments.enumerated()), id: \.offset) { _, segment in
                        switch segment {
                        case .done: RoundedRectangle(cornerRadius: 1.5).fill(doneColor).frame(height: 3)
                        case .current: RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(height: 3)
                        case .upcoming: RoundedRectangle(cornerRadius: 1.5).fill(upcomingColor).frame(height: 3)
                        case .missing: Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                        }
                    }
                }
                .frame(height: 3)
            }
        }
    }
}
