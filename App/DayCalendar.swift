import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

struct CalendarOpenRequest: Equatable {
    enum Target: Equatable {
        case today, newEvent
        case event(String, Date)
    }

    let id = UUID()
    let target: Target
}

/// The selected interval and the presentation have one identity, even on the first press.
struct CalendarEventSlot: Identifiable {
    let id = UUID()
    let start: Date
    let end: Date

    init(day: Date, proposedStart: Date?) {
        let date = proposedStart ?? JapanTime.calendar.startOfDay(for: day).addingTimeInterval(9 * 3600)
        start = date
        end = date.addingTimeInterval(proposedStart == nil ? 3600 : TaskPlanning.defaultPlacementDuration)
    }
}

struct DayCalendar: View {
    private enum Display: String, CaseIterable {
        case day = "日"
        case week = "週"
        case month = "月"
    }
    @ObservedObject var model: AppModel
    let active: Bool
    @Binding var openRequest: CalendarOpenRequest?
    @State private var pendingEvent: CalendarOpenRequest.Target?

    @State private var day = JapanTime.calendar.startOfDay(for: .now)
    @State private var display: Display = .day
    @State private var dayScrollRequest = 0
    @State private var googleEvents: [ScheduleItem] = []
    @State private var plannerEvents: [ScheduleItem] = []
    @State private var plannerError: String?
    @State private var confirmColorImport = false
    @State private var importingColors = false
    @State private var colorImportResult: String?
    @State private var localFeed: TaskPlanning.DayFeed?
    @State private var taskFeed: TaskPlanning.DayFeed?
    @State private var pickerTime = Date.now
    @State private var taskFilter: TaskPlanning.CalendarTaskFilter = .active
    @State private var recentlyPlaced: [Int: Date] = [:]
    @State private var recentlyCompleted: Set<Int> = []
    @Environment(\.scenePhase) private var scenePhase
    @State private var refreshTaskFeed = true
    @State private var googleError: String?
    @State private var localError: String?
    @State private var loading = false
    @State private var requestID: UUID?
    @State private var showTasks = false
    @State private var showConnection = false
    @AppStorage("lifecore.calendar.display-colors") private var colorData = Data()
    @State private var sharedColors: [EventColorKey: SharedEventColor] = [:]
    @State private var colorWrites: Set<EventColorKey> = []
    @State private var colorError: String?
    @State private var dragPosition: CGPoint?
    @State private var dragTitle = ""
    @State private var dropInProgress = false
    @State private var dropError: String?
    @State private var dropSaved: Date?
    @StateObject private var taskChanges = ServerTaskListModel()
    @ObservedObject private var journeys = CalendarJourneyStore.shared
    @ObservedObject private var clocks = CalendarAlarmSync.shared
    @State private var showJourneys = false
    @State private var completingTask = false
    @State private var completionError: String?
    @State private var dropSurface: CalendarDropSurface?
    @State private var dropViewport = CGRect.null
    @State private var contentWidth: CGFloat = 0
    @State private var inspectedEvent: ScheduleItem?
    @State private var displayedEvent: ScheduleItem?
    @State private var showTaskColumn = true
    @State private var placement: DropPlacement?
    @State private var newEventSlot: CalendarEventSlot?
    @State private var timelineZoom: CGFloat = 1
    @State private var showWorkActuals = false
    @State private var actuals: [CalendarActual] = []
    @State private var actualError: String?
    @Environment(\.horizontalSizeClass) private var widthClass

    private struct DropPlacement: Identifiable {
        let id = UUID()
        let task: TaskPlanning.UnscheduledTask
        let start: Date
        let original: ScheduleItem?
        var allowsRescheduling = false
    }

    private var usesInspector: Bool { usesTaskColumn && contentWidth >= 820 }

    private var usesTaskColumn: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && widthClass == .regular && display != .month
    }

    private var calendarEvents: [ScheduleItem] {
        sourceEvents + journeys.legs.map(\.block)
    }

    private var sourceEvents: [ScheduleItem] {
        let items = googleEvents + plannerEvents + (localFeed?.calendarItems(in: period) ?? [])
        let completed = recentlyCompleted.union(items.filter { $0.taskCompleted == true }.compactMap(\.linkedTaskID))
        return items.map { item in
            var display = item
            if let id = item.linkedTaskID, completed.contains(id) { display.taskCompleted = true }
            return display
        }
    }

    private var scheduleEnds: [Int: Date] {
        TaskPlanning.calendarScheduleEnds(tasks: taskChanges.page(for: .open).tasks,
                                          events: calendarEvents, saved: recentlyPlaced)
    }

    private var hiddenTasks: Set<Int> {
        let completed = recentlyCompleted.union(calendarEvents.filter { $0.taskCompleted == true }.compactMap(\.linkedTaskID))
        return TaskPlanning.hiddenCalendarTasks(ends: scheduleEnds, completed: completed, at: pickerTime)
    }

    private var availableTasks: [TaskPlanning.UnscheduledTask] {
        let hidden = hiddenTasks
        return (taskFeed?.unscheduled ?? []).filter { $0.completed != true && !hidden.contains($0.id) }
    }

    private var pastTaskEvents: [TaskPlanning.DayFeed.Event] {
        (localFeed?.items ?? []).filter { event in
            guard !event.marker, let item = event.item, item.taskCompleted == false else { return false }
            return item.end <= pickerTime
        }
    }

    private var events: [ScheduleItem] {
        ScheduleItem.today(calendarEvents, on: day)
    }

    private var mondayCalendar: Calendar {
        var calendar = JapanTime.calendar
        calendar.firstWeekday = 2
        return calendar
    }

    private var period: DateInterval {
        let calendar = mondayCalendar
        if display == .month { return calendar.dateInterval(of: .month, for: day)! }
        return calendar.dateInterval(of: display == .week ? .weekOfYear : .day, for: day)!
    }

    private var weekDays: [Date] {
        (0..<7).compactMap { mondayCalendar.date(byAdding: .day, value: $0, to: period.start) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("今日") {
                    day = JapanTime.calendar.startOfDay(for: .now)
                    dayScrollRequest += 1
                }
                Spacer()
                Picker("カレンダーの表示", selection: $display) {
                    ForEach(Display.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 210)
                Spacer()
                if !legacyColorCandidates.isEmpty {
                    Button("端末の予定色を同期", systemImage: "paintpalette") {
                        confirmColorImport = true
                    }
                    .labelStyle(.iconOnly)
                    .disabled(importingColors || loading)
                    .confirmationDialog("表示中の予定色を同期", isPresented: $confirmColorImport,
                                        titleVisibility: .visible) {
                        Button("同期する") { Task { await importLegacyColors() } }
                    } message: {
                        Text("この端末に保存された色を、共有の色が未設定の予定に反映します。")
                    }
                }
                Button("移動時間", systemImage: "tram") { showJourneys = true }
                    .labelStyle(.iconOnly)
                Button("予定を追加", systemImage: "plus") { openNewEvent(at: nil) }
                    .labelStyle(.iconOnly)
                    .accessibilityValue(newEventSlot.map { JapanTime.clock($0.start) } ?? "")
                Link(destination: LIFECOREPanel.calendar.url) {
                    Label("Webカレンダー", systemImage: "safari").labelStyle(.iconOnly)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if display != .month {
                Picker("表示内容", selection: $showWorkActuals) {
                    Text("予定のみ").tag(false)
                    Text("予定と実績").tag(true)
                }
                .pickerStyle(.menu)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                if showWorkActuals, let actualError {
                    Button("実績の再取得｜" + actualError) { Task { await loadActuals(period) } }
                        .font(.caption).padding(.horizontal, 16)
                }
            }
            if let colorImportResult {
                Text(colorImportResult)
                    .font(.footnote)
                    .padding(.horizontal, 16)
            }
            if display == .day {
                Toolbar(day: $day)
            } else if display == .week {
                weekToolbar
            }
            Divider()
            if localError != nil || plannerError != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if let localError { Text(localError) }
                    if let plannerError { Text(plannerError) }
                    HStack {
                        Button("再読み込み") {
                            refreshTaskFeed = true
                            Task { await load(period, reset: false) }
                        }
                        Button("接続設定") { showConnection = true }
                    }
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.thinMaterial)
            }
            if let googleError {
                Text("Googleカレンダー：\(googleError)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
            }
            if loading { ProgressView().frame(maxWidth: .infinity).padding(4) }
            if let message = journeys.message {
                Text(message).font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
            if let warning = clocks.warning {
                Text(warning).font(.caption).foregroundStyle(.orange).padding(.horizontal)
            }
            HStack(spacing: 0) {
                if usesTaskColumn && showTaskColumn {
                    taskColumn
                    Divider()
                }
                switch display {
                case .day:
                    DayTimeline(day: day, items: events, actuals: showWorkActuals ? actuals : nil,
                                scrollRequest: dayScrollRequest, openEvent: inspect,
                                dropTask: placeDroppedTask, eventColor: eventColor, updateDropSurface: { dropSurface = $0 },
                                updateDropViewport: { dropViewport = $0 }, dragPoint: dragPosition, dragViewport: dropViewport,
                                previewDrag: previewDrag, finishDrag: finishDrag, zoom: $timelineZoom, addAt: { openNewEvent(at: $0) }, swipePeriod: stepPeriod)
                        .id(day)
                        .frame(maxHeight: .infinity)
                case .week:
                    WeekTimeline(days: weekDays, selected: day,
                                 items: calendarEvents, actuals: showWorkActuals ? actuals : nil,
                                 openDay: { day = $0; display = .day },
                                 openEvent: inspect, dropTask: placeDroppedTask, eventColor: eventColor, updateDropSurface: { dropSurface = $0 },
                                 updateDropViewport: { dropViewport = $0 }, dragPoint: dragPosition, dragViewport: dropViewport,
                                 previewDrag: previewDrag, finishDrag: finishDrag, zoom: $timelineZoom, addAt: { openNewEvent(at: $0) }, swipePeriod: stepPeriod)
                        .id(period.start)
                        .frame(maxHeight: .infinity)
                case .month:
                    monthCalendar.simultaneousGesture(periodSwipe)
                }
                if usesInspector, let inspectedEvent {
                    Divider()
                    NavigationStack {
                        eventDetail(inspectedEvent, close: { self.inspectedEvent = nil }).id(inspectedEvent.id)
                    }
                    .frame(width: 245)
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack {
                Spacer()
                Button("やること", systemImage: "checklist") {
                    pickerTime = .now
                    if usesTaskColumn { showTaskColumn.toggle() }
                    else { showTasks = true }
                }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("やること")
                    .accessibilityIdentifier("day-calendar-tasks")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .overlay(alignment: .topLeading) {
            GeometryReader { proxy in
                if let point = dragPosition {
                    let origin = proxy.frame(in: .global).origin
                    let destination = dropDate(at: point)
                    if let surface = dropSurface, let start = destination,
                       let column = surface.days.firstIndex(where: { JapanTime.calendar.isDate($0, inSameDayAs: start) }) {
                        let elapsed = start.timeIntervalSince(surface.days[column])
                        let height = min(dragDuration, 86400 - elapsed) / 3600 * surface.hourHeight
                        RoundedRectangle(cornerRadius: 5)
                            .fill(.blue.opacity(0.22))
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 3])) }
                            .frame(width: max(1, surface.columnWidth - 4), height: max(1, height))
                            .position(x: surface.frame.minX - origin.x + surface.gutter + (CGFloat(column) + 0.5) * surface.columnWidth,
                                      y: surface.frame.minY - origin.y + elapsed / 3600 * surface.hourHeight + height / 2)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dragTitle).lineLimit(1)
                        Text(destination.map { dateAndTime($0) + "〜" + JapanTime.clock($0.addingTimeInterval(dragDuration)) } ?? "時間枠へ移動")
                            .font(.caption)
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(10)
                    .frame(width: 190, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.blue, lineWidth: 2) }
                    .position(x: min(max(95, point.x - origin.x), max(95, proxy.size.width - 95)),
                              y: max(32, point.y - origin.y - 44))
                }
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            if dropInProgress { ProgressView("予定を保存中").padding(8).background(.regularMaterial, in: Capsule()) }
            else if let dropError {
                Button { self.dropError = nil } label: {
                    Label(dropError, systemImage: "exclamationmark.circle").padding(8)
                }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            } else if let dropSaved {
                Label("保存しました · " + dateAndTime(dropSaved), systemImage: "checkmark.circle")
                    .padding(8).background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("calendar-drop-saved")
                    .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        .onChange(of: usesInspector) { _, wide in
            if !wide { inspectedEvent = nil }
        }
        .tint(.blue)
        .environment(\.calendar, JapanTime.calendar)
        .environment(\.timeZone, JapanTime.zone)
        .background(Color(uiColor: .systemBackground))
        .task(id: active && showWorkActuals && display != .month ? period : nil) {
            guard active, showWorkActuals, display != .month else { return }
            await loadActuals(period)
        }
        .task(id: active ? period : nil) {
            if active { await load(period, reset: true) }
        }
        .task(id: active ? openRequest : nil) {
            guard active, let request = openRequest else { return }
            openRequest = nil
            pendingEvent = nil
            displayedEvent = nil
            inspectedEvent = nil
            display = .day
            switch request.target {
            case .today:
                day = JapanTime.calendar.startOfDay(for: .now)
                dayScrollRequest += 1
            case .newEvent:
                day = JapanTime.calendar.startOfDay(for: .now)
                openNewEvent(at: nil)
            case .event(let id, let date):
                day = date
                if !revealEvent(id) { pendingEvent = request.target }
            }
        }
        .onChange(of: events) { _, _ in
            if case .event(let id, let date)? = pendingEvent, date == day, revealEvent(id) {
                pendingEvent = nil
            }
        }
        .onChange(of: day) { _, current in
            if case .event(_, let date)? = pendingEvent, current != date { pendingEvent = nil }
        }
        .task(id: active ? scheduleEnds.values.filter { $0 > pickerTime }.min() : nil) {
            guard active, let next = scheduleEnds.values.filter({ $0 > pickerTime }).min() else { return }
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
            catch { return }
            if !Task.isCancelled { pickerTime = max(next, .now) }
        }
        .onChange(of: active) { _, active in
            guard active else { return }
            pickerTime = .now
            if display == .day && JapanTime.calendar.isDateInToday(day) { dayScrollRequest += 1 }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            pickerTime = .now
            if active && display == .day && JapanTime.calendar.isDateInToday(day) { dayScrollRequest += 1 }
        }
        .task(id: active && (showTasks || (usesTaskColumn && showTaskColumn))) {
            guard active, showTasks || (usesTaskColumn && showTaskColumn) else { return }
            #if DEBUG
            if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" { return }
            #endif
            await taskChanges.refresh(.open)
        }
        .sheet(isPresented: $showTasks) {
            CalendarTaskSheet(day: day, tasks: availableTasks, pastEvents: pastTaskEvents,
                              hiddenTasks: hiddenTasks, now: pickerTime, filter: $taskFilter, taskList: taskChanges,
                              loading: loading,
                              error: taskFeed == nil ? localError : nil,
                              completionError: completionError, completing: completingTask,
                              complete: completeCalendarTask) { taskID, interval in
                didPlace(taskID, in: interval)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showJourneys) {
            NavigationStack { CalendarJourneySettings(store: journeys) }
        }
        .sheet(item: $newEventSlot) { slot in
            NavigationStack {
                NewCalendarEvent(slot: slot, items: calendarEvents) { date in
                    newEventSlot = nil
                    refreshAfterSave(date)
                }
            }
            .id(slot.id)
        }
        .sheet(item: $placement) { selection in
            NavigationStack {
                SchedulePlacement(task: selection.task, day: selection.start,
                                  proposedStart: selection.start, original: selection.original,
                                  allowsRescheduling: selection.allowsRescheduling) { interval in
                    placement = nil
                    didPlace(selection.task.id, in: interval)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { placement = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $showConnection) {
            NavigationStack {
                TodayScreen(model: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("閉じる") { showConnection = false }
                        }
                    }
            }
            .onDisappear {
                refreshTaskFeed = true
                Task { await load(period, reset: false) }
            }
        }
        .sheet(item: $displayedEvent) { event in
            NavigationStack {
                eventDetail(event, close: { displayedEvent = nil })
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func revealEvent(_ id: String) -> Bool {
        guard let item = events.first(where: { $0.id == id }) else { return false }
        inspect(item)
        return true
    }

    private func inspect(_ event: ScheduleItem) {
        var selected = event
        if let leg = journeys.legs.first(where: { "journey:" + $0.key == event.id }) {
            guard let original = sourceEvents.first(where: { $0.journeyKey == leg.id }) else { return }
            selected = original
        }
        if usesInspector { inspectedEvent = selected }
        else { displayedEvent = selected }
    }

    private func eventDetail(_ presented: ScheduleItem, close: @escaping () -> Void) -> some View {
        let event = calendarEvents.first { $0.id == presented.id } ?? presented
        return List {
            if let id = event.linkedTaskID ?? CalendarWorkDrag.taskID(event) {
                NavigationLink("タスクの詳細を編集") {
                    CalendarLinkedTaskEditor(taskID: id) { refreshAfterSave(event.start) }
                }
                CalendarTaskNameEditor(taskID: id, title: event.title, important: event.calendarImportant,
                                       completed: event.taskCompleted == true) {
                    refreshAfterSave(event.start)
                }
                .id(id)
                QuickImportantButton(taskID: id) {
                    refreshAfterSave(event.start)
                }
                if event.taskCompleted != true {
                    Button("タスクを完了", systemImage: "checkmark.circle") {
                        completeCalendarTask(id, onSuccess: close)
                    }
                    .disabled(completingTask || dropInProgress)
                }
                if let completionError {
                    Text(completionError).font(.footnote).foregroundStyle(.red)
                }
            } else if CalendarEventNameEditor.canRename(event) {
                CalendarEventNameEditor(item: event) { await load(period, reset: false) }
            } else {
                ImportantTaskTitle(title: event.title, important: event.calendarImportant,
                                   completed: event.taskCompleted == true).font(.headline)
            }
            if event.isDeadline == true {
                LabeledContent("期限", value: event.allDay ? JapanTime.date(event.start) : dateAndTime(event.start))
            } else if event.taskCompleted != true, let id = CalendarWorkDrag.taskID(event) {
                let task = TaskPlanning.UnscheduledTask(taskId: id, summary: event.title, deadlineDate: nil)
                NavigationLink {
                    SchedulePlacement(task: task, day: event.start, proposedStart: event.start, original: event) { interval in
                        close()
                        didPlace(id, in: interval)
                    }
                } label: {
                    VStack(spacing: 9) {
                        LabeledContent("開始", value: dateAndTime(event.start))
                        LabeledContent("終了", value: dateAndTime(event.end))
                    }
                }
                .accessibilityHint("開始・終了日時を変更")
            } else if event.taskCompleted != true, GoogleCalendarMove.canOffer(event) {
                NavigationLink {
                    GoogleCalendarMove(item: event, start: event.start) { saved in
                        close()
                        refreshAfterSave(saved)
                    }
                } label: {
                    VStack(spacing: 9) {
                        LabeledContent("開始", value: dateAndTime(event.start))
                        LabeledContent("終了", value: dateAndTime(event.end))
                    }
                }
            } else {
                LabeledContent("開始", value: event.allDay ? JapanTime.date(event.start) : dateAndTime(event.start))
                if !event.allDay && event.end.timeIntervalSince(event.start) > 1 {
                    LabeledContent("終了", value: dateAndTime(event.end))
                }
            }
            if let source = event.calendarSource {
                LabeledContent("予定の種類", value: source.title)
            }
            if !event.allDay && event.isDeadline != true &&
                (event.plannerKind == "fixed" || event.travelLocation != nil || journeys.legs.contains(where: { $0.id == event.journeyKey })) {
                CalendarJourneyDetail(store: journeys, item: event)
            }
            if !event.allDay && (event.plannerKind == "fixed" || event.googleColorCalendar != nil) {
                SavedCalendarAlarms(event: event).id(event.journeyKey)
            }
            Section("表示色") {
                ForEach(EventDisplayColor.allCases) { entry in
                    Button {
                        saveColor(entry, for: event)
                    } label: {
                        HStack {
                            Circle().fill(entry == .standard ? defaultEventColor(event) : entry.color).frame(width: 14, height: 14)
                            Text(entry.rawValue)
                            Spacer()
                            if selectedColor(for: event) == entry { Image(systemName: "checkmark") }
                        }.foregroundStyle(.primary)
                    }.buttonStyle(.plain)
                    .disabled(eventColorKey(event).map { colorWrites.contains($0) } ?? false)
                }
            }
            if let colorError { Text(colorError).font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("予定")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる", action: close)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var taskColumn: some View {
        let page = taskChanges.page(for: .open)
        let choices = TaskPlanning.calendarTaskChoices(availableTasks, listed: page.tasks,
                                                       pastEvents: pastTaskEvents, hidden: hiddenTasks,
                                                       filter: taskFilter, now: pickerTime)
        return VStack(alignment: .leading, spacing: 4) {
            Text("やること").font(.headline).padding([.top, .horizontal], 12)
            Text("タスク名を長押しして時間枠へ移動").font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("calendar-drag-instructions")
                .padding(.horizontal, 12)
            Picker("タスクの絞り込み", selection: $taskFilter) {
                ForEach(TaskPlanning.CalendarTaskFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 8)
            List {
                if let completionError { Text(completionError).font(.footnote).foregroundStyle(.secondary) }
                if taskFeed == nil, let localError { Text(localError).font(.footnote) }
                else if loading && taskFeed == nil { ProgressView() }
                else if choices.isEmpty && !page.loading && page.nextOffset == nil && page.message == nil {
                    Text("該当するタスクはありません").foregroundStyle(.secondary)
                }
                ForEach(choices) { choice in
                    let task = choice.task
                    taskColumnRow(choice)
                        .accessibilityIdentifier("calendar-unscheduled-\(task.id)")
                        .modifier(CalendarTaskCompletionSwipe(disabled: completingTask || dropInProgress) {
                            completeCalendarTask(task)
                        })
                }
                CalendarTaskPageControls(model: taskChanges)
            }
            .listStyle(.plain)
        }
        .frame(width: 200)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    @ViewBuilder
    private func taskColumnRow(_ choice: TaskPlanning.CalendarTaskChoice) -> some View {
        let task = choice.task
        let label = CalendarTaskChoiceTitle(task: task, categoryColor: task.category.map(categoryTint))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        if choice.allowsRescheduling {
            Button { choose(task, allowsRescheduling: true) } label: { label }
        } else {
            label.modifier(CalendarDragTarget(title: task.summary, payload: "lifecore-calendar-new:\(task.id)",
                            duration: TaskPlanning.defaultPlacementDuration, open: { choose(task) },
                            previewDrag: previewDrag, finishDrag: finishDrag))
        }
    }

    private func categoryTint(_ category: String) -> Color {
        let palette: [Color] = [.blue, .mint, .orange, .purple, .pink, .teal]
        let index = category.utf8.reduce(0) { ($0 * 31 + Int($1)) % palette.count }
        return palette[index]
    }

    private func choose(_ task: TaskPlanning.UnscheduledTask, allowsRescheduling: Bool = false) {
        placement = .init(task: task, start: day.addingTimeInterval(9 * 3600), original: nil,
                          allowsRescheduling: allowsRescheduling)
    }

    private func completeCalendarTask(_ task: TaskPlanning.UnscheduledTask) {
        completeCalendarTask(task.id) {}
    }

    private func completeCalendarTask(_ taskID: Int, onSuccess: @escaping () -> Void) {
        guard !completingTask, !dropInProgress else { return }
        completingTask = true
        completionError = nil
        Task {
            defer { completingTask = false }
            do {
                let current: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(taskID)")
                guard current.id == taskID, current.completed || current.workRevision != nil else {
                    throw ServerTasks.Failure.invalidResponse
                }
                if !current.completed { try await taskChanges.complete(current) }
                recentlyCompleted.insert(taskID)
                recentlyPlaced.removeValue(forKey: taskID)
                onSuccess()
                refreshTaskFeed = true
                await load(period, reset: false)
            } catch {
                completionError = error.localizedDescription
            }
        }
    }

    @State private var dragDuration: TimeInterval = TaskPlanning.defaultPlacementDuration

    @State private var dragGrabOffset: CGFloat = 0

    private func previewDrag(_ title: String, _ point: CGPoint?, duration: TimeInterval, grab: CalendarDragGrab?) {
        if dragPosition == nil, point != nil {
            dragGrabOffset = grab.flatMap { dropSurface?.verticalGrabOffset(for: $0) } ?? 0
        }
        dragDuration = duration
        dragTitle = title
        dragPosition = point
    }

    private func dropDate(at point: CGPoint) -> Date? {
        guard let surface = dropSurface else { return nil }
        let visibleGrid = dropViewport.intersection(surface.frame)
        guard let adjustedPoint = CalendarDragEdge.dropPoint(at: point, in: visibleGrid) else { return nil }
        return surface.date(at: adjustedPoint, verticalGrabOffset: dragGrabOffset)
    }

    private func finishDrag(_ value: String, _ point: CGPoint?) {
        defer {
            dragPosition = nil
            dragGrabOffset = 0
        }
        guard let point, let date = dropDate(at: point) else { return }
        _ = placeDroppedTask(value, on: date)
    }

    private func placeDroppedTask(_ value: String, on start: Date) -> Bool {
        guard placement == nil, !loading, !dropInProgress, !completingTask else { return false }
        let parts = value.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return false }
        if parts[0] == "lifecore-calendar-new",
           let id = Int(parts[1]), let task = availableTasks.first(where: { $0.id == id }) {
            saveDrop(taskID: task.id, original: nil, start: start)
            return true
        }
        if parts[0] == "lifecore-calendar-move",
           let original = (googleEvents + plannerEvents).first(where: { $0.id == String(parts[1]) }),
           GoogleCalendarMove.canOffer(original), original.start != start {
            saveDrop(taskID: nil, original: original, start: start)
            return true
        }
        guard parts[0] == "lifecore-calendar-move",
              let original = localFeed?.items.compactMap(\.item).first(where: { $0.id == String(parts[1]) }),
              let id = CalendarWorkDrag.taskID(original), original.start != start else { return false }
        saveDrop(taskID: id, original: original, start: start)
        return true
    }

    private func saveDrop(taskID: Int?, original: ScheduleItem?, start: Date) {
        dropInProgress = true
        dropError = nil
        dropSaved = nil
        Task {
            defer { dropInProgress = false }
            do {
                #if DEBUG
                if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
                    dropSaved = start
                    return
                }
                #endif
                if let taskID {
                    let detail = try await TaskPlanning.detail(taskID)
                    guard SchedulePlacement.canSave(detail, original: original) else {
                        throw TaskPlanning.PlanningFailure.taskUpdated
                    }
                    let duration = original.map { $0.end.timeIntervalSince($0.start) } ?? TaskPlanning.defaultPlacementDuration
                    let update = try TaskPlanning.ScheduleUpdate(revision: detail.scheduleRevision, start: start,
                                                                 end: start.addingTimeInterval(duration))
                    try await TaskPlanning.schedule(taskID, update: update)
                    didPlace(taskID, in: DateInterval(start: start, duration: duration))
                } else if let original {
                    try await GoogleCalendarMove.move(original, to: start)
                    refreshAfterSave(start)
                }
                if let original, inspectedEvent?.id == original.id { inspectedEvent = nil }
                dropSaved = start
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    if dropSaved == start { dropSaved = nil }
                }
            } catch {
                dropError = error.localizedDescription
            }
        }
    }

    private func didPlace(_ taskID: Int, in interval: DateInterval) {
        pickerTime = .now
        recentlyPlaced[taskID] = interval.end
        refreshAfterSave(interval.start)
        Task { await taskChanges.refresh(.open) }
    }

    private func refreshAfterSave(_ date: Date) {
        refreshTaskFeed = true
        let previous = period
        day = JapanTime.calendar.startOfDay(for: date)
        if period == previous { Task { await load(previous, reset: false) } }
    }

    private enum EventDisplayColor: String, CaseIterable, Codable, Identifiable {
        case standard = "標準", blue = "青", red = "赤", green = "緑", orange = "オレンジ", purple = "紫"
        var id: Self { self }
        var hex: String? {
            switch self {
            case .standard: return nil
            case .blue: return "#007aff"
            case .red: return "#ff3b30"
            case .green: return "#34c759"
            case .orange: return "#ff9500"
            case .purple: return "#af52de"
            }
        }
        var color: Color {
            switch self {
            case .standard: return .accentColor
            case .blue: return .blue
            case .red: return .red
            case .green: return .green
            case .orange: return .orange
            case .purple: return .purple
            }
        }
    }

    private var eventColors: [String: EventDisplayColor] {
        (try? JSONDecoder().decode([String: EventDisplayColor].self, from: colorData)) ?? [:]
    }

    private var legacyColorCandidates: [(EventColorKey, EventDisplayColor)] {
        guard googleError == nil, localError == nil else { return [] }
        let legacyColors = eventColors
        let googleIdCounts = Dictionary(grouping: googleEvents) { $0.googleEventId ?? $0.id }
        return calendarEvents.compactMap { item in
            guard let key = eventColorKey(item), key.source != "planner",
                  sharedColors[key] == nil, let color = legacyColors[item.id], color.hex != nil else { return nil }
            if key.source == "google" && googleIdCounts[key.event]?.count != 1 { return nil }
            return (key, color)
        }
    }

    private func importLegacyColors() async {
        guard !importingColors else { return }
        importingColors = true
        defer { importingColors = false }
        let interval = period
        do {
            try await loadSharedColors(interval)
        } catch {
            colorImportResult = "共有の色を確認できませんでした。"
            return
        }
        guard interval == period else { return }
        let candidates = legacyColorCandidates
        var imported = 0
        var failed = 0
        for (key, color) in candidates {
            guard colorWrites.insert(key).inserted else { continue }
            defer { colorWrites.remove(key) }
            do {
                let saved: SharedEventColor = try await ServerTasks.send(
                    path: "/api/calendar-app/event-colors", method: "PATCH",
                    body: JSONEncoder().encode(EventColorChange(key: key, color: color.hex, revision: 0))
                )
                guard saved.key == key else { throw ServerTasks.Failure.invalidResponse }
                if saved.revision >= (sharedColors[key]?.revision ?? 0) { sharedColors[key] = saved }
                imported += 1
            } catch ServerTasks.Failure.conflict(_) {
                try? await loadSharedColors(interval)
            } catch {
                failed += 1
            }
        }
        colorImportResult = failed == 0
            ? "予定色を\(imported)件同期しました。"
            : "\(imported)件同期しました。\(failed)件は同期できませんでした。"
    }

    private func eventColor(_ item: ScheduleItem) -> Color {
        if item.id.hasPrefix("journey:") { return .teal }
        if item.taskCompleted == true { return .gray }
        let color = selectedColor(for: item)
        return color == .standard ? defaultEventColor(item) : color.color
    }

    private func defaultEventColor(_ item: ScheduleItem) -> Color {
        if TaskPlanning.isVideoReview(title: item.title, category: item.taskCategory) { return .orange }
        if item.isDeadline == true { return .red }
        switch item.calendarSource {
        case .fixed: return .purple
        case .google: return .teal
        case .work: return .blue
        case nil: return .accentColor
        }
    }

    private func selectedColor(for item: ScheduleItem) -> EventDisplayColor {
        if let key = eventColorKey(item), let saved = sharedColors[key] {
            return EventDisplayColor.allCases.first { $0.hex == saved.color?.lowercased() } ?? .standard
        }
        return eventColors[item.id] ?? .standard
    }

    private func saveColor(_ entry: EventDisplayColor, for item: ScheduleItem) {
        colorError = nil
        guard let key = eventColorKey(item) else {
            var colors = eventColors
            colors[item.id] = entry == .standard ? nil : entry
            if let data = try? JSONEncoder().encode(colors) { colorData = data }
            return
        }
        guard colorWrites.insert(key).inserted else { return }
        let interval = period
        Task {
            defer { colorWrites.remove(key) }
            do {
                try await loadSharedColors(interval)
                let body = EventColorChange(key: key, color: entry.hex,
                                            revision: sharedColors[key]?.revision ?? 0)
                let saved: SharedEventColor = try await ServerTasks.send(
                    path: "/api/calendar-app/event-colors", method: "PATCH",
                    body: JSONEncoder().encode(body))
                guard saved.key == key else { throw ServerTasks.Failure.invalidResponse }
                if saved.revision >= (sharedColors[key]?.revision ?? 0) { sharedColors[key] = saved }
            } catch let failure as ServerTasks.Failure {
                if case .conflict = failure {
                    try? await loadSharedColors(interval)
                    colorError = "別の端末で色が変更されました。色を選び直してください。"
                } else {
                    colorError = "表示色を同期できませんでした。"
                }
            } catch {
                colorError = "表示色を同期できませんでした。"
            }
        }
    }

    private func eventColorKey(_ item: ScheduleItem) -> EventColorKey? {
        if let id = item.plannerEventId {
            return .init(source: "planner", calendar: "planner", event: id)
        }
        if let calendar = item.googleColorCalendar ?? item.googleCalendar, !calendar.isEmpty {
            return .init(source: "google", calendar: calendar, event: item.googleEventId ?? item.id)
        }
        guard item.id.hasPrefix("lifecore-") else { return nil }
        return .init(source: "local", calendar: "local", event: String(item.id.dropFirst("lifecore-".count)))
    }

    private func loadSharedColors(_ interval: DateInterval) async throws {
        let result: SharedEventColors = try await ServerTasks.send(path: "/api/calendar-app/event-colors", query: [
            .init(name: "start", value: TaskPlanning.dayString(interval.start)),
            .init(name: "end", value: TaskPlanning.dayString(interval.end))
        ])
        for entry in result.items where entry.revision >= (sharedColors[entry.key]?.revision ?? 0) {
            sharedColors[entry.key] = entry
        }
    }

    private struct EventColorKey: Hashable {
        let source: String
        let calendar: String
        let event: String
    }

    private struct SharedEventColors: Decodable { let items: [SharedEventColor] }

    private struct SharedEventColor: Decodable {
        let source: String
        let calendarId: String
        let eventId: String
        let color: String?
        let revision: Int
        var key: EventColorKey { .init(source: source, calendar: calendarId, event: eventId) }
    }

    private struct EventColorChange: Encodable {
        let key: EventColorKey
        let color: String?
        let revision: Int

        enum CodingKeys: String, CodingKey {
            case source, calendar = "calendar_id", event = "event_id", color
            case revision = "expected_revision", request = "request_id"
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(key.source, forKey: .source)
            try values.encode(key.calendar, forKey: .calendar)
            try values.encode(key.event, forKey: .event)
            try values.encode(color, forKey: .color)
            try values.encode(revision, forKey: .revision)
            try values.encode(UUID(), forKey: .request)
        }
    }

    private func dateAndTime(_ time: Date) -> String {
        JapanTime.date(time) + " " + JapanTime.clock(time)
    }

    private var weekToolbar: some View {
        HStack {
            Button { stepWeek(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("前の週")
            Spacer()
            if let last = weekDays.last {
                Text(JapanTime.date(period.start) + " 〜 " + JapanTime.date(last))
                    .font(.headline)
                    .accessibilityIdentifier("calendar-week-range")
            }
            Spacer()
            Button { stepWeek(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("次の週")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func stepWeek(_ direction: Int) {
        if let next = mondayCalendar.date(byAdding: .weekOfYear, value: direction, to: day) {
            day = next
        }
    }

    private func loadActuals(_ interval: DateInterval) async {
        struct Feed: Decodable { let items: [CalendarActual] }
        actualError = nil
        actuals = []
        do {
            let feed: Feed = try await ServerTasks.send(path: "/api/calendar-app/actual-events", query: [
                .init(name: "start", value: TaskPlanning.dayString(interval.start)),
                .init(name: "end", value: TaskPlanning.dayString(interval.end))
            ])
            guard !Task.isCancelled, showWorkActuals, period == interval else { return }
            actuals = feed.items
        } catch {
            guard !Task.isCancelled, showWorkActuals, period == interval else { return }
            actualError = error.localizedDescription
        }
    }

    private func openNewEvent(at start: Date?) {
        newEventSlot = CalendarEventSlot(day: day, proposedStart: start)
    }

    private var periodSwipe: some Gesture {
        DragGesture(minimumDistance: 40)
            .onEnded { value in
                let x = value.translation.width
                let y = value.translation.height
                guard abs(x) >= 65, abs(x) > abs(y) * 1.6 else { return }
                stepPeriod(x < 0 ? 1 : -1)
            }
    }

    private func stepPeriod(_ amount: Int) {
        guard dragPosition == nil else { return }
        let component: Calendar.Component = display == .month ? .month : display == .week ? .weekOfYear : .day
        if let next = mondayCalendar.date(byAdding: component, value: amount, to: day) {
            day = next
        }
    }

    private var monthCalendar: some View {
        let calendar = mondayCalendar
        let month = calendar.dateInterval(of: .month, for: day)!
        let leading = (calendar.component(.weekday, from: month.start) + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: day)?.count ?? 0
        return List {
            Section {
                HStack {
                    Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.borderless).accessibilityLabel("前の月")
                    Spacer()
                    Text(day.formatted(.dateTime.year().month().locale(Locale(identifier: "ja_JP")))).font(.headline)
                    Spacer()
                    Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.borderless).accessibilityLabel("次の月")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                    ForEach(Array("月火水木金土日".enumerated()), id: \.offset) { entry in
                        Text(String(entry.element)).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(0..<((leading + count + 6) / 7 * 7), id: \.self) { index in
                        if index >= leading, index < leading + count,
                           let date = calendar.date(byAdding: .day, value: index - leading, to: month.start) {
                            let items = ScheduleItem.today(calendarEvents, on: date)
                            Button { day = date } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(index - leading + 1)).font(.caption.weight(.semibold))
                                    ForEach(items.prefix(2)) { item in
                                        ImportantTaskTitle(title: item.calendarDisplayTitle, important: item.calendarImportant,
                                                           completed: item.taskCompleted == true)
                                            .font(.caption2).lineLimit(1).foregroundStyle(eventColor(item))
                                    }
                                    if items.count > 2 { Text("+\(items.count - 2)").font(.caption2) }
                                }
                                .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                                .padding(3)
                                .background(calendar.isDate(date, inSameDayAs: day) ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.06))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(JapanTime.date(date) + "、予定\(items.count)件")
                            .onLongPressGesture { openNewEvent(at: date.addingTimeInterval(9 * 3600)) }
                            .accessibilityAction(named: Text("予定を追加")) {
                                openNewEvent(at: date.addingTimeInterval(9 * 3600))
                            }
                        } else {
                            Color.clear.frame(height: 58)
                        }
                    }
                }
            }
            Section(JapanTime.date(day)) {
                if events.isEmpty && !loading && localError == nil && plannerError == nil {
                    Text("予定はありません").foregroundStyle(.secondary)
                }
                ForEach(events) { event in
                    Button { inspect(event) } label: {
                        LabeledContent {
                            Text(event.timeLabel)
                        } label: {
                            Label {
                                ImportantTaskTitle(title: event.calendarDisplayTitle, important: event.calendarImportant,
                                                   completed: event.taskCompleted == true)
                            } icon: {
                                Image(systemName: "circle.fill")
                            }
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(eventColor(event))
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func shiftMonth(_ offset: Int) {
        if let next = mondayCalendar.date(byAdding: .month, value: offset, to: day) { day = next }
    }

    private func load(_ interval: DateInterval, reset: Bool) async {
        guard interval == period, !Task.isCancelled else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
            let start = interval.start
            let nextDay = mondayCalendar.date(byAdding: .day, value: 1, to: start)!
            let thirdDay = mondayCalendar.date(byAdding: .day, value: 2, to: start)!
            googleEvents = interval.duration > 86400 ? [
                ScheduleItem(id: "week-first", title: "週の予定",
                             start: start.addingTimeInterval(9 * 3600),
                             end: start.addingTimeInterval(10 * 3600), allDay: false,
                             googleCalendar: "fixture", googleETag: "fixture"),
                ScheduleItem(id: "week-second", title: "別の日の予定",
                             start: nextDay.addingTimeInterval(9 * 3600),
                             end: nextDay.addingTimeInterval(10 * 3600), allDay: false),
                ScheduleItem(id: "week-all-day", title: "終日の予定",
                             start: nextDay, end: thirdDay, allDay: true)
            ] : [
                ScheduleItem(id: "layout-wide", title: "表示幅を確認する",
                             start: start.addingTimeInterval(9 * 3600),
                             end: start.addingTimeInterval(10 * 3600), allDay: false,
                             googleCalendar: "fixture", googleETag: "fixture"),
                ScheduleItem(id: "layout-left", title: "重なる予定の一つ目",
                             start: start.addingTimeInterval(10 * 3600),
                             end: start.addingTimeInterval(11 * 3600), allDay: false),
                ScheduleItem(id: "layout-right", title: "重なる予定の二つ目",
                             start: start.addingTimeInterval(10 * 3600 + 900),
                             end: start.addingTimeInterval(11 * 3600), allDay: false)
            ]
            localFeed = .init(items: [], unscheduled: [
                .init(taskId: 424242, summary: "配置を確認するタスク", deadlineDate: nil)
            ], unscheduledCount: 1)
            updateTaskFeed(from: localFeed)
            googleError = nil
            localError = nil
            loading = false
            return
        }
        #endif
        if reset {
            journeys.update([])
            googleEvents = []
            plannerEvents = []
            localFeed = nil
        }
        googleError = nil
        localError = nil
        plannerError = nil
        let request = UUID()
        requestID = request
        loading = true
        defer { if requestID == request { loading = false } }
        async let google = fetchGoogle(interval)
        async let local = fetchLocal(interval)
        async let planner = fetchPlanner(interval)
        let (localResult, plannerResult) = await (local, planner)
        guard !Task.isCancelled, period == interval, requestID == request else { return }
        switch localResult {
        case .success(let feed):
            localFeed = feed
            updateTaskFeed(from: feed)
            for event in feed.items where !event.marker {
                guard let id = event.taskId, let item = event.item else { continue }
                if item.end == recentlyPlaced[id] { recentlyPlaced.removeValue(forKey: id) }
                if item.taskCompleted == true { recentlyCompleted.remove(id) }
            }
        case .failure(let error): localError = "LIFECOREの作業予定を取得できませんでした。\n" + error.localizedDescription
        }
        switch plannerResult {
        case .success(let items): plannerEvents = items
        case .failure(let error): plannerError = error.localizedDescription
        }
        loading = false
        Task { try? await loadSharedColors(interval) }
        let googleResult = await google
        guard !Task.isCancelled, period == interval, requestID == request else { return }
        let widgetGoogle: [ScheduleItem]?
        switch googleResult {
        case .success(let items):
            googleEvents = items
            widgetGoogle = items.map { item in
                var copy = item
                copy.travelLocation = nil
                return copy
            }
        case .failure(let error):
            googleError = error.localizedDescription
            if case .googleReconnect? = error as? CalendarConnection.Failure { widgetGoogle = [] }
            else { widgetGoogle = nil }
        }
        journeys.update(sourceEvents)
        Task { await clocks.refresh(force: true) }
        if CalendarWidgetCache.update(interval, fixed: try? plannerResult.get(), google: widgetGoogle,
                                      work: (try? localResult.get())?.calendarItems(in: interval)) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSchedule.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: CalendarWidgetCache.nextKind)
        }
        if case .event(let id, let date)? = pendingEvent, day == date {
            pendingEvent = nil
            if !revealEvent(id) { dropError = "予定の詳細を取得できませんでした。" }
        }
    }

    private func updateTaskFeed(from feed: TaskPlanning.DayFeed?) {
        guard refreshTaskFeed, let feed else { return }
        taskFeed = feed
        refreshTaskFeed = false
    }

    private func fetchGoogle(_ interval: DateInterval) async -> Result<[ScheduleItem], Error> {
        do {
            return .success(try await CalendarConnection.fetchAll(in: interval, includeLocations: true))
        } catch { return .failure(error) }
    }

    private func fetchPlanner(_ interval: DateInterval) async -> Result<[ScheduleItem], Error> {
        do { return .success(try await TaskPlanning.plannerEvents(in: interval)) }
        catch { return .failure(error) }
    }

    private func fetchLocal(_ interval: DateInterval) async -> Result<TaskPlanning.DayFeed, Error> {
        do { return .success(try await TaskPlanning.events(in: interval)) }
        catch { return .failure(error) }
    }

    private struct Toolbar: View {
        @Binding var day: Date

        var body: some View {
            let calendar = mondayCalendar
            let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
            let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            VStack(spacing: 8) {
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("前の日")
                    Spacer()
                    Text(JapanTime.date(day)).font(.headline)
                    Spacer()
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("次の日")
                }
                HStack(spacing: 3) {
                    ForEach(0..<7) { index in
                        if let date = calendar.date(byAdding: .day, value: index, to: week) {
                            let selected = calendar.isDate(date, inSameDayAs: day)
                            Button {
                                day = calendar.startOfDay(for: date)
                            } label: {
                                VStack(spacing: 2) {
                                    Text(weekdays[calendar.component(.weekday, from: date) - 1])
                                        .font(.caption2)
                                    Text(String(calendar.component(.day, from: date))).font(.subheadline.weight(.medium))
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selected ? Color.red : .clear, in: RoundedRectangle(cornerRadius: 22))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(JapanTime.date(date))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }

        private var mondayCalendar: Calendar {
            var calendar = JapanTime.calendar
            calendar.firstWeekday = 2
            return calendar
        }

        private func step(_ direction: Int) {
            if let next = JapanTime.calendar.date(byAdding: .day, value: direction, to: day) { day = next }
        }
    }
}

private struct CalendarTaskChoiceTitle: View {
    let task: TaskPlanning.UnscheduledTask
    var categoryColor: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ImportantTaskTitle(title: task.summary, important: task.priority == "高").foregroundStyle(.primary)
            if let category = task.category, !category.isEmpty {
                Label(category, systemImage: "circle.fill")
                    .font(.caption)
                    .foregroundStyle(categoryColor ?? .secondary)
            }
            if let deadline = task.deadlineDate {
                Text("期限 " + deadline).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct CalendarTaskCompletionSwipe: ViewModifier {
    let disabled: Bool
    let complete: () -> Void

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { action }
            .swipeActions(edge: .leading, allowsFullSwipe: false) { action }
    }

    private var action: some View {
        Button("完了", systemImage: "checkmark", action: complete)
            .tint(.green)
            .disabled(disabled)
    }
}

private struct CalendarTaskPageControls: View {
    @ObservedObject var model: ServerTaskListModel

    var body: some View {
        let page = model.page(for: .open)
        if page.loading {
            ProgressView("一覧のタスクを取得中")
        } else if page.message != nil {
            Button("一覧のタスクを再読み込み") { Task { await model.refresh(.open) } }
        } else if page.nextOffset != nil {
            Button("さらに表示") { Task { await model.loadMore(.open) } }
        }
    }
}

private struct CalendarTaskSheet: View {
    let day: Date
    let tasks: [TaskPlanning.UnscheduledTask]
    let pastEvents: [TaskPlanning.DayFeed.Event]
    let hiddenTasks: Set<Int>
    let now: Date
    @Binding var filter: TaskPlanning.CalendarTaskFilter
    @ObservedObject var taskList: ServerTaskListModel
    let loading: Bool
    let error: String?
    let completionError: String?
    let completing: Bool
    let complete: (TaskPlanning.UnscheduledTask) -> Void
    let didSave: (Int, DateInterval) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Selection?

    private struct Selection: Hashable {
        let task: TaskPlanning.UnscheduledTask
        var allowsRescheduling = false
    }

    var body: some View {
        let page = taskList.page(for: .open)
        let choices = TaskPlanning.calendarTaskChoices(tasks, listed: page.tasks, pastEvents: pastEvents,
                                                       hidden: hiddenTasks, filter: filter, now: now)
        NavigationStack {
            List {
                Picker("タスクの絞り込み", selection: $filter) {
                    ForEach(TaskPlanning.CalendarTaskFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.menu)
                if let completionError { Text(completionError).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.secondary) }
                else if loading && choices.isEmpty { ProgressView("タスクを取得中") }
                else if choices.isEmpty && !page.loading && page.nextOffset == nil && page.message == nil {
                    Text("該当するタスクはありません").foregroundStyle(.secondary)
                }
                ForEach(choices) { choice in
                    let task = choice.task
                    Button {
                        selection = .init(task: task, allowsRescheduling: choice.allowsRescheduling)
                    } label: {
                        CalendarTaskChoiceTitle(task: task)
                    }
                    .accessibilityIdentifier("calendar-unscheduled-\(task.id)")
                    .modifier(CalendarTaskCompletionSwipe(disabled: completing) { complete(task) })
                }
                CalendarTaskPageControls(model: taskList)
            }
            .navigationTitle("やること")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selection) { selected in
                SchedulePlacement(task: selected.task, day: day, allowsRescheduling: selected.allowsRescheduling) { interval in
                    didSave(selected.task.id, interval)
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
        }
    }
}

struct CalendarDurationPicker: View {
    static let presets = [15, 30, 60, 90]
    let start: Date
    let end: Date
    let selectEnd: (Date) -> Void

    @State private var custom = false
    @State private var hours = 0
    @State private var minutes = 0

    static func finish(from start: Date, minutes: Int) -> Date? {
        guard minutes > 0 else { return nil }
        return start.addingTimeInterval(Double(minutes) * 60)
    }

    private static func label(_ value: Int) -> String {
        let h = value / 60, m = value % 60
        return (h > 0 ? "\(h)時間" : "") + (m > 0 ? "\(m)分" : "")
    }

    private var total: Int { Int(end.timeIntervalSince(start) / 60) }
    private var range: String {
        let prefix = JapanTime.calendar.isDate(start, inSameDayAs: end) ? "" : JapanTime.date(end) + " "
        return JapanTime.clock(start) + "〜" + prefix + JapanTime.clock(end)
    }

    private func apply(_ value: Int) {
        guard let finish = Self.finish(from: start, minutes: value) else { return }
        custom = false
        selectEnd(finish)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("所要時間")
                Spacer()
                Button {
                    let value = min(max(total, 1), 24 * 60 - 1)
                    hours = value / 60
                    minutes = value % 60
                    custom.toggle()
                } label: {
                    Label(total > 0 ? Self.label(total) : "時間を指定", systemImage: "clock")
                }
                .accessibilityHint("時間と分を指定")
                .accessibilityIdentifier("calendar-duration-custom")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { shortcuts }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) { shortcuts }
            }
            if custom {
                // Commit both units at once so an existing task cannot autosave a half-edited duration.
                HStack {
                    Picker("時間", selection: $hours) {
                        ForEach(0..<24, id: \.self) { Text("\($0)時間").tag($0) }
                    }
                    Picker("分", selection: $minutes) {
                        ForEach(0..<60, id: \.self) { Text("\($0)分").tag($0) }
                    }
                    Spacer()
                    Button("適用") { apply(hours * 60 + minutes) }
                        .disabled(hours == 0 && minutes == 0)
                }
                .pickerStyle(.menu)
            }
            Text(end > start ? range : "終了は開始より後にしてください。")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityIdentifier("calendar-duration-range")
        }
        .accessibilityElement(children: .contain)
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    private var shortcuts: some View {
        ForEach(Self.presets, id: \.self) { value in
            Button { apply(value) } label: {
                Text(Self.label(value))
                    .font(.subheadline).fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(total == value ? Color.white : Color.accentColor)
                    .background(Color.accentColor.opacity(total == value ? 1 : 0.12),
                                in: RoundedRectangle(cornerRadius: 9))
            }
            .accessibilityIdentifier("calendar-duration-\(value)")
            .accessibilityAddTraits(total == value ? .isSelected : [])
        }
    }
}

struct SchedulePlacement: View {
    let task: TaskPlanning.UnscheduledTask
    let original: ScheduleItem?
    let allowsRescheduling: Bool
    let didSave: (DateInterval) -> Void

    @State private var start: Date
    @State private var end: Date
    @State private var detail: TaskPlanning.Detail?
    @State private var saving = false
    @State private var error: String?
    @State private var availability: [ScheduleItem]?
    @State private var availabilityDay: Date?
    @State private var availabilityFailed = false
    @State private var editedDates = false
    @State private var saved = false

    init(task: TaskPlanning.UnscheduledTask, day: Date, proposedStart: Date? = nil,
         original: ScheduleItem? = nil, allowsRescheduling: Bool = false, didSave: @escaping (DateInterval) -> Void) {
        self.task = task
        self.original = original
        self.allowsRescheduling = allowsRescheduling
        self.didSave = didSave
        let start = proposedStart ?? JapanTime.calendar.date(byAdding: .hour, value: 9, to: day) ?? day
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(original.map { $0.end.timeIntervalSince($0.start) } ?? TaskPlanning.defaultPlacementDuration))
    }

    var body: some View {
        let day = JapanTime.calendar.startOfDay(for: start)
        Form {
            Section { Text(task.summary) }
            Section {
                DatePicker("開始", selection: Binding(get: { start }, set: { value in
                    editedDates = true
                    moveStart(to: value)
                }))
                DatePicker("終了", selection: Binding(get: { end }, set: { value in
                    editedDates = true
                    end = value
                }))
                CalendarDurationPicker(start: start, end: end) { finish in
                    editedDates = true
                    end = finish
                }
            }
            .disabled(saving || (allowsRescheduling && detail == nil))
            Section("空き時間の候補") {
                if availabilityDay != day || availability == nil && !availabilityFailed {
                    ProgressView("予定を確認中")
                } else if availabilityFailed {
                    Text("予定を取得できなかったため、空き時間を確認できません。")
                        .foregroundStyle(.secondary)
                } else if let availability {
                    let duration = max(60, end.timeIntervalSince(start))
                    let suggestions = Self.availableTimes(on: day, duration: duration, items: availability, now: .now)
                    if suggestions.isEmpty {
                        Text("この日の8:00〜22:00に候補はありません。").foregroundStyle(.secondary)
                    }
                    ForEach(suggestions, id: \.self) { slot in
                        Button(JapanTime.clock(slot) + "〜" + JapanTime.clock(slot.addingTimeInterval(duration))) {
                            Task { await save(at: slot) }
                        }
                        .accessibilityHint("この時間で予定を保存")
                        .disabled(saving || detail.map { canSave($0) } != true || end <= start)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            if saving { ProgressView("保存中") }
            else if detail == nil, error == nil { ProgressView("タスクを取得中") }
            if !editingExisting || error != nil && detail != nil {
                Button(editingExisting ? "再試行" : "予定に入れる") { Task { await save() } }
                    .accessibilityIdentifier("calendar-placement-save")
                    .disabled(saving || detail.map { canSave($0) } != true || end <= start)
            }
        }
        .navigationTitle("作業予定")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, JapanTime.zone)
        .interactiveDismissDisabled(saving)
        .modifier(CalendarDateAutosave(range: autosaveRange) { await save(range: $0) })
        .task(id: day) { await loadAvailability(day) }
        .task {
            do {
                let loaded = try await TaskPlanning.detail(task.id)
                guard canSave(loaded) else { throw TaskPlanning.PlanningFailure.taskUpdated }
                try Task.checkCancellation()
                if allowsRescheduling, loaded.scheduleMode == "timed",
                   let currentStart = CalendarConnection.Boundary(date: nil, dateTime: loaded.scheduleAt).parsed(),
                   let currentEnd = CalendarConnection.Boundary(date: nil, dateTime: loaded.scheduleEndAt).parsed(),
                   currentEnd > currentStart {
                    end = start.addingTimeInterval(currentEnd.timeIntervalSince(currentStart))
                }
                detail = loaded
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func moveStart(to date: Date) {
        let duration = end.timeIntervalSince(start)
        start = date
        end = date.addingTimeInterval(duration > 0 ? duration : TaskPlanning.defaultPlacementDuration)
    }

    private func loadAvailability(_ day: Date) async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
            availabilityDay = day
            availability = []
            return
        }
        #endif
        availability = nil
        availabilityFailed = false
        availabilityDay = day
        do {
            guard let interval = JapanTime.calendar.dateInterval(of: .day, for: day) else {
                throw CalendarConnection.Failure.invalidData
            }
            async let google = try? CalendarConnection.fetchAll(in: interval)
            async let local = TaskPlanning.day(day)
            async let planner = TaskPlanning.plannerEvents(in: interval)
            let (googleItems, localFeed, plannerItems) = try await (google, local, planner)
            try Task.checkCancellation()
            let localItems = localFeed.items.filter { !$0.marker && $0.taskId != task.id }.compactMap(\.item)
            availability = (googleItems ?? []) + plannerItems + localItems
        } catch {
            if !Task.isCancelled { availabilityFailed = true }
        }
    }

    nonisolated static func availableTimes(on day: Date, duration: TimeInterval, items: [ScheduleItem], now: Date) -> [Date] {
        let calendar = JapanTime.calendar
        guard let first = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day),
              let last = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: day),
              duration.isFinite, duration > 0 else { return [] }
        let busy = items.filter { !$0.allDay }
        let step: TimeInterval = 15 * 60
        let startIndex = Int(ceil(max(0, now.timeIntervalSince(first)) / step))
        let firstCandidate = first.addingTimeInterval(Double(startIndex) * step)
        guard firstCandidate.addingTimeInterval(duration) <= last else { return [] }
        var result: [Date] = []
        var candidate = firstCandidate
        while candidate.addingTimeInterval(duration) <= last && result.count < 6 {
            let end = candidate.addingTimeInterval(duration)
            if !busy.contains(where: { $0.start < end && $0.end > candidate }) {
                result.append(candidate)
            }
            candidate = candidate.addingTimeInterval(step)
        }
        return result
    }

    private var editingExisting: Bool {
        original != nil || (allowsRescheduling && detail?.canSchedule == false)
    }

    private var autosaveRange: DateInterval? {
        guard editingExisting, editedDates, !saved, end > start,
              detail.map({ canSave($0) }) == true else { return nil }
        if let original, start == original.start && end == original.end { return nil }
        return DateInterval(start: start, end: end)
    }

    private func canSave(_ detail: TaskPlanning.Detail) -> Bool {
        Self.canSave(detail, original: original, allowsRescheduling: allowsRescheduling)
    }

    static func canSave(_ detail: TaskPlanning.Detail, original: ScheduleItem?, allowsRescheduling: Bool = false) -> Bool {
        guard let original else {
            if detail.canSchedule { return true }
            return allowsRescheduling && detail.approved && detail.effectiveWorkState != "completed"
                && ["all_day", "timed"].contains(detail.scheduleMode)
        }
        return detail.approved && detail.effectiveWorkState != "completed" && detail.scheduleMode == "timed"
            && CalendarConnection.Boundary(date: nil, dateTime: detail.scheduleAt).parsed() == original.start
            && CalendarConnection.Boundary(date: nil, dateTime: detail.scheduleEndAt).parsed() == original.end
    }

    private func save(at candidate: Date? = nil, range: DateInterval? = nil) async {
        let selectedStart = range?.start ?? start
        let selectedEnd = range?.end ?? end
        guard !saving, !saved, let detail, canSave(detail), selectedEnd > selectedStart else { return }
        let date = candidate ?? selectedStart
        let finish = candidate.map { $0.addingTimeInterval(selectedEnd.timeIntervalSince(selectedStart)) } ?? selectedEnd
        saving = true
        error = nil
        defer { saving = false }
        do {
            let update = try TaskPlanning.ScheduleUpdate(revision: detail.scheduleRevision, start: date, end: finish)
            try await TaskPlanning.schedule(task.id, update: update)
            saved = true
            didSave(DateInterval(start: date, end: finish))
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure { self.detail = nil }
            error = failure.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct NewCalendarEvent: View {
    @Environment(\.dismiss) private var dismiss
    private enum Kind: String, CaseIterable {
        case event = "予定"
        case meeting = "ミーティング"
        case call = "通話"
    }

    private enum Destination: String, CaseIterable {
        case fixed = "LIFECOREの固定予定"
        case google = "Googleカレンダー"
    }

    @State private var title = ""
    @State private var kind: Kind = .event
    @State private var destination: Destination = .fixed
    @State private var venue = ""
    @State private var alarmRule = EventAlarmRule()
    @State private var pendingGoogleKey: String?
    @State private var fixedDraft: TaskPlanning.FixedEventDraft?
    @State private var eventSaved = false
    @State private var googlePreviewError = false
    @State private var addTask = true
    @State private var taskRequestID = UUID()
    @State private var createdTaskID: Int?
    @State private var submittedTask: ServerTasks.Draft?
    @State private var projects: [ServerTasks.Taxonomy.Project] = []
    @State private var projectID: String?
    @State private var projectError = false
    @State private var start: Date
    @State private var end: Date
    @State private var saving = false
    @State private var error: String?
    @State private var creationID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    @State private var previewItems: [ScheduleItem]?
    @State private var previewFailed = false
    let didSave: (Date) -> Void

    init(slot: CalendarEventSlot, items: [ScheduleItem], didSave: @escaping (Date) -> Void) {
        _start = State(initialValue: slot.start)
        _end = State(initialValue: slot.end)
        _previewItems = State(initialValue: items)
        self.didSave = didSave
    }

    var body: some View {
        Form {
            Section {
                TextField("予定名", text: $title)
                Picker("種類", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("保存先", selection: $destination) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField(destination == .fixed ? "対面の場所（任意・この端末のみ）" : "対面の場所（Googleに保存）", text: $venue)
                Toggle("タスクにも追加", isOn: $addTask)
                if addTask {
                    Picker("プロジェクト", selection: $projectID) {
                        Text("未設定").tag(nil as String?)
                        ForEach(projects) { project in
                            Text(project.title + "（" + project.businessName + "）").tag(Optional(project.id))
                        }
                    }
                    if projectError {
                        Button("プロジェクトを再取得") { Task { await loadProjects() } }
                    }
                }
            }
            .disabled(saving || fixedDraft != nil || eventSaved)
            Section {
                DatePicker("開始", selection: Binding(get: { start }, set: { date in
                    end = date.addingTimeInterval(max(60, end.timeIntervalSince(start)))
                    start = date
                }))
                DatePicker("終了", selection: $end)
                CalendarDurationPicker(start: start, end: end) { end = $0 }
            }
            .disabled(saving || fixedDraft != nil || eventSaved)
            AlarmPicker(title: title, place: venue, values: $alarmRule)
                .disabled(saving || fixedDraft != nil || eventSaved)
            if previewItems?.contains(where: { !$0.allDay && $0.isDeadline != true && $0.start < end && $0.end > start }) == true {
                Label("既存の予定と重なります", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if previewFailed || googlePreviewError {
                Section {
                    if previewFailed {
                        Text("一部のLIFECORE予定との重なりを確認できませんでした。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if googlePreviewError {
                        Text("Googleカレンダーの予定を取得できませんでした。LIFECOREの固定予定は保存できます。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
        }
        .navigationTitle("予定を追加")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, JapanTime.zone)
        .interactiveDismissDisabled(saving)
        .task { await loadProjects() }
        .task(id: previewRange) {
            await loadPreview(in: previewRange)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "保存中" : error != nil && (eventSaved || fixedDraft != nil) ? "再試行" : "保存") { Task { await save() } }
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || end <= start)
            }
        }
    }

    private var previewRange: DateInterval {
        let calendar = JapanTime.calendar
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: max(start, end))
        return DateInterval(start: first, end: calendar.date(byAdding: .day, value: 1, to: last) ?? last)
    }

    private func loadPreview(in range: DateInterval) async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" { return }
        #endif
        previewFailed = false
        googlePreviewError = false
        previewItems = nil
        async let google = try? CalendarConnection.fetchAll(in: range)
        async let planner = try? TaskPlanning.plannerEvents(in: range)
        async let local = try? TaskPlanning.events(in: range)
        let (plannerItems, localFeed) = await (planner, local)
        guard !Task.isCancelled, range == previewRange else { return }
        let lifecore = (plannerItems ?? []) + (localFeed?.items.compactMap(\.item) ?? [])
        previewFailed = plannerItems == nil || localFeed == nil
        if plannerItems != nil || localFeed != nil { previewItems = lifecore }
        let googleItems = await google
        guard !Task.isCancelled, range == previewRange else { return }
        googlePreviewError = googleItems == nil
        if let googleItems { previewItems = lifecore + googleItems }
    }

    private func loadProjects() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" { return }
        #endif
        do {
            projects = try await ServerTasks.taxonomy().projects
            projectError = false
        } catch {
            if !Task.isCancelled { projectError = true }
        }
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        error = nil
        do {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let eventTitle = kind == .event ? trimmed : kind.rawValue + "｜" + trimmed
            let place = venue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !eventSaved {
                switch destination {
                case .fixed:
                    if fixedDraft == nil {
                        fixedDraft = try await TaskPlanning.fixedEventDraft(title: eventTitle, start: start, end: end)
                        var rule = alarmRule
                        rule.onsite = EventAlarmRule.defaults(eventTitle, place).onsite
                        fixedDraft?.alarms = rule
                    }
                    if let fixedDraft {
                        let id = try await TaskPlanning.createFixedEvent(fixedDraft)
                        if !place.isEmpty { CalendarJourneyStore.shared.remember(id: "planner-" + id, venue: place) }
                    }
                case .google:
                    let key = try await CalendarConnection.create(title: eventTitle, start: start, end: end, id: creationID,
                                                                   location: place.isEmpty ? nil : place)
                    if alarmRule != EventAlarmRule() { pendingGoogleKey = key }
                }
                eventSaved = true
            }
            var problems: [String] = []
            if addTask && createdTaskID == nil {
                var task = TaskItem(id: taskRequestID, title: eventTitle)
                task.projectID = projectID
                task.project = projects.first(where: { $0.id == projectID })?.title
                let draft = submittedTask ?? ServerTasks.Draft(task)
                submittedTask = draft
                do {
                    createdTaskID = try await ServerTasks.create(draft)
                } catch {
                    problems.append("タスクの登録結果は未確認です。" + error.localizedDescription)
                }
            }
            if let key = pendingGoogleKey {
                do {
                    let feed = try await CalendarAlarmSync.read()
                    if feed.rules[key] != alarmRule {
                        try await CalendarAlarmSync.write(key: key, rule: alarmRule, revision: feed.revision)
                    }
                    pendingGoogleKey = nil
                } catch {
                    problems.append("アラームの設定は未確認です。" + error.localizedDescription)
                }
            }
            Task { await CalendarAlarmSync.shared.refresh(force: true) }
            if !problems.isEmpty {
                let taskStatus = createdTaskID == nil ? "" : "タスクも登録済みです。"
                self.error = (["予定は保存済みです。" + taskStatus] + problems).joined(separator: "\n")
                return
            }
            didSave(start)
        } catch {
            let prefix = destination == .google ? "Googleカレンダーへの保存を確認できませんでした。" : ""
            self.error = prefix + error.localizedDescription
        }
    }
}

struct CalendarActual: Decodable, Identifiable {
    let id: String
    let summary: String
    let start: CalendarConnection.Boundary
    let end: CalendarConnection.Boundary
    let seconds: Double

    var item: ScheduleItem? {
        guard let start = start.parsed(), let end = end.parsed(), end >= start, seconds.isFinite else { return nil }
        return .init(id: id, title: summary, start: start,
                     end: start.addingTimeInterval(max(1, min(seconds, end.timeIntervalSince(start)))),
                     allDay: false)
    }

    var duration: String {
        let actual = Int(min(31_536_000, max(0, seconds.rounded(.down))))
        return actual < 60 ? "\(actual)秒" : "\(actual / 60)分"
    }
}
