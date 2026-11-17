import AppIntents
import SwiftUI
import WidgetKit

struct NextImportantTaskProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
        let task: WatchTask?
    }

    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, task: WatchTask(id: UUID(), title: "請求書を送る", due: nil,
                                         scheduled: nil, started: false))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> Entry {
        let tasks = WatchSnapshot.read()?.tasks ?? []
        return Entry(date: .now, task: tasks.first(where: \.started) ?? tasks.first)
    }
}

struct NextImportantTaskWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LIFECORE.NextImportantTask", provider: NextImportantTaskProvider()) { entry in
            VStack(alignment: .leading, spacing: 5) {
                Label("次の重要タスク", systemImage: "flag.fill").font(.caption.weight(.semibold))
                if let task = entry.task {
                    Text(task.title).font(.headline).lineLimit(2).privacySensitive()
                    HStack {
                        if !task.started {
                            Button(intent: StartImportantTask(id: task.id)) {
                                Label("着手", systemImage: "play.fill")
                            }
                        }
                        if task.criteria != nil {
                            Link(destination: AppRoute.task(task.id).url) {
                                Label("確認", systemImage: "checkmark.circle")
                            }
                        } else {
                            Button(intent: FinishImportantTask(id: task.id)) {
                                Label("完了", systemImage: "checkmark")
                            }
                        }
                    }
                    .font(.caption)
                } else {
                    Text("未完了の重要タスクはありません。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(entry.task.map { AppRoute.task($0.id).url })
        }
        .configurationDisplayName("次の重要タスク")
        .description("次にやる重要タスクを確認し、着手・完了を記録します。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
