import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct TaskFocusWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivity.self) { context in
            HStack {
                VStack(alignment: .leading) {
                    Text("作業中").font(.caption)
                    Text(context.attributes.title).font(.headline).lineLimit(1).privacySensitive()
                }
                Spacer()
                clock(context.state)
                if let sessionID = context.attributes.sessionID, let revision = context.state.revision {
                    let paused = context.state.pausedElapsed != nil || context.state.pausedRemaining != nil
                    Button(intent: ChangeFocusTimer(sessionID: sessionID, resume: paused, revision: revision)) {
                        Image(systemName: paused ? "play.fill" : "pause.fill")
                    }
                    .accessibilityLabel(paused ? "再開" : "一時停止")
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
