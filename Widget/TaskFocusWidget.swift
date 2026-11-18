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
                    let paused = context.state.pausedRemaining != nil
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
            if let remaining = state.pausedRemaining {
                Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
            } else {
                Text(timerInterval: state.startedAt...state.endsAt, countsDown: true)
            }
        }
            .monospacedDigit()
            .accessibilityLabel("残り時間")
    }
}
