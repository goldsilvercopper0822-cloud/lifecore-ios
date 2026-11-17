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
            }
            .padding()
            .widgetURL(AppRoute.task(context.attributes.taskID).url)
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
            .widgetURL(AppRoute.task(context.attributes.taskID).url)
        }
    }

    private func clock(_ state: FocusActivity.ContentState) -> some View {
        Text(timerInterval: state.startedAt...state.endsAt, countsDown: true)
            .monospacedDigit()
            .accessibilityLabel("残り時間")
    }
}
