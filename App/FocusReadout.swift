import SwiftUI

struct FocusReadout: View {
    let title: String
    let remaining: Int

    private var clock: String {
        String(format: "%02d:%02d", remaining / 60, remaining % 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("ポモドーロ", systemImage: "timer")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(clock)
                .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                .accessibilityLabel("残り\(remaining / 60)分\(remaining % 60)秒")
            ProgressView(value: Double(remaining), total: 1500)
                .accessibilityHidden(true)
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
                let remaining = max(0, 1500 - max(0, timer.workSeconds) - liveSeconds)
                FocusReadout(title: timer.taskTitle, remaining: remaining)
            }
        }
        .buttonStyle(.plain)
        .task(id: "\(timer.id):\(timer.revision):\(timer.workSeconds):\(timer.status)") {
            receivedAt = .now
        }
        .accessibilityHint("タスク詳細を開きます")
    }
}
