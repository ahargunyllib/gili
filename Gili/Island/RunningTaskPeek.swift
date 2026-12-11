import SwiftUI

/// The peek for a running task: its symbol on the left, its progress on the right.
enum RunningTaskPeek {
    static func content(for task: RunningTask) -> PeekContent {
        PeekContent {
            Image(systemName: task.symbol)
        } trailing: {
            RunningTaskProgress(task: task)
        }
    }
}

private struct RunningTaskProgress: View {
    let task: RunningTask

    var body: some View {
        if let progress = task.progress {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
        } else {
            ProgressView()
                .controlSize(.small)
        }
    }
}
