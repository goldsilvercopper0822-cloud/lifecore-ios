import SwiftUI

struct FocusReadout: View {
    let title: String
    let elapsed: Int

    private var clock: String {
        String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("作業時間", systemImage: "timer")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(clock)
                .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                .accessibilityLabel("経過\(elapsed / 60)分\(elapsed % 60)秒")
            Text(title).font(.subheadline).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

struct HomeFocusBoard: View {
    let timer: HomeData.Timer
    let openTask: () -> Void
    @State private var receivedAt = Date.now

    var body: some View {
        Button(action: openTask) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let liveSeconds = timer.status == "running"
                    ? max(0, Int(context.date.timeIntervalSince(receivedAt))) : 0
                FocusReadout(title: timer.taskTitle, elapsed: max(0, timer.workSeconds) + liveSeconds)
            }
        }
        .buttonStyle(.plain)
        .task(id: "\(timer.id):\(timer.revision):\(timer.workSeconds):\(timer.status)") {
            receivedAt = .now
        }
        .accessibilityHint("タスク詳細を開きます")
    }
}
