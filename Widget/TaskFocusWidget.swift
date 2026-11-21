import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct TaskFocusWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivity.self) { context in
            let paused = context.state.pausedElapsed != nil || context.state.pausedRemaining != nil
            HStack(spacing: 14) {
                VStack(alignment: .leading) {
                    Label(paused ? "一時停止中" : "作業中", systemImage: "timer").font(.caption).foregroundStyle(.secondary)
                    Text(context.attributes.title).font(.headline).lineLimit(1).privacySensitive()
                }
                Spacer()
                clock(context.state).font(.title2.weight(.semibold))
                if let sessionID = context.attributes.sessionID, let revision = context.state.revision {
                    Button(intent: ChangeFocusTimer(sessionID: sessionID, resume: paused, revision: revision)) {
                        Image(systemName: paused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(paused ? "再開" : "一時停止")
                    Button(intent: FinishFocusTimer(sessionID: sessionID, revision: revision)) {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("計測を終了")
                }
            }
            .padding()
            .widgetURL(destination(context.attributes))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "timer") }
                DynamicIslandExpandedRegion(.trailing) { clock(context.state) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.title).lineLimit(1).privacySensitive()
                }
            } compactLeading: {
                Image(systemName: "timer")
            } compactTrailing: {
                clock(context.state)
                    .frame(maxWidth: 58)
            } minimal: {
                Image(systemName: "timer")
            }
            .widgetURL(destination(context.attributes))
        }
    }

    private func destination(_ attributes: FocusActivity) -> URL {
        (attributes.serverTaskID.map(AppRoute.serverTask) ?? .task(attributes.taskID)).url
    }

    private func clock(_ state: FocusActivity.ContentState) -> some View {
        Group {
            if let elapsed = state.pausedElapsed ?? state.pausedRemaining.map({ max(0, 1500 - $0) }) {
                Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
            } else {
                Text(state.startedAt, style: .timer)
            }
        }
            .monospacedDigit()
            .accessibilityLabel("経過時間")
    }
}
