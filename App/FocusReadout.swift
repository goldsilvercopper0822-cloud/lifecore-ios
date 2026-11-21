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

struct FocusDial: View {
    let elapsed: Int

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let hours = elapsed / 3600
            let label = hours > 0
                ? String(format: "%d:%02d:%02d", hours, elapsed / 60 % 60, elapsed % 60)
                : String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.08))
                Circle().strokeBorder(Color.accentColor.opacity(0.25), lineWidth: max(2, size * 0.025))
                Image(systemName: "timer")
                    .font(.system(size: size * 0.13))
                    .offset(y: -size * 0.23)
                    .foregroundStyle(Color.accentColor)
                Text(label)
                    .font(.system(size: size * 0.20, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, size * 0.1)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("経過時間")
        .accessibilityValue("\(elapsed / 60)分\(elapsed % 60)秒")
    }
}
