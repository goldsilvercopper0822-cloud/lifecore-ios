import SwiftUI

struct DayCalendar: View {
    private enum Display: String, CaseIterable {
        case day = "日"
        case week = "週"
        case month = "月"
    }
    @ObservedObject var model: AppModel
    let active: Bool

    @State private var day = JapanTime.calendar.startOfDay(for: .now)
    @State private var display: Display = .day
    @State private var googleEvents: [ScheduleItem] = []
    @State private var localFeed: TaskPlanning.DayFeed?
    @State private var googleError: String?
    @State private var localError: String?
    @State private var loading = false
    @State private var requestID: UUID?
    @State private var showTasks = false
    @State private var showConnection = false
    @State private var displayedEvent: ScheduleItem?

    private var events: [ScheduleItem] {
        ScheduleItem.today(googleEvents + (localFeed?.items.compactMap(\.item) ?? []), on: day)
    }

    private var mondayCalendar: Calendar {
        var calendar = JapanTime.calendar
        calendar.firstWeekday = 2
        return calendar
    }

    private var period: DateInterval {
        let calendar = mondayCalendar
        return calendar.dateInterval(of: display == .week ? .weekOfYear : .day, for: day)!
    }

    private var weekDays: [Date] {
        (0..<7).compactMap { mondayCalendar.date(byAdding: .day, value: $0, to: period.start) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("今日") { day = JapanTime.calendar.startOfDay(for: .now) }
                Spacer()
                Picker("カレンダーの表示", selection: $display) {
                    ForEach(Display.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 210)
                Spacer()
                Link(destination: LIFECOREPanel.calendar.url) {
                    Label("Webカレンダー", systemImage: "safari").labelStyle(.iconOnly)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if display == .day {
                Toolbar(day: $day)
            } else if display == .week {
                weekToolbar
            }
            Divider()
            if googleError != nil || localError != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if let googleError { Text(googleError) }
                    if let localError { Text(localError) }
                    HStack {
                        Button("再読み込み") { Task { await load(period, reset: false) } }
                        Button("接続設定") { showConnection = true }
                    }
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.thinMaterial)
            }
            if loading { ProgressView().frame(maxWidth: .infinity).padding(4) }
            switch display {
            case .day:
                DayTimeline(day: day, items: events) { displayedEvent = $0 }
                    .id(day)
                    .frame(maxHeight: .infinity)
            case .week:
                WeekTimeline(days: weekDays, selected: day,
                             items: googleEvents + (localFeed?.items.compactMap(\.item) ?? []),
                             openDay: { day = $0; display = .day },
                             openEvent: { displayedEvent = $0 })
                    .id(period.start)
                    .frame(maxHeight: .infinity)
            case .month:
                monthCalendar
            }
            Divider()
            HStack {
                Spacer()
                Button("やること", systemImage: "checklist") { showTasks = true }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("やること")
                    .accessibilityIdentifier("day-calendar-tasks")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .tint(.red)
        .environment(\.calendar, JapanTime.calendar)
        .environment(\.timeZone, JapanTime.zone)
        .background(Color(uiColor: .systemBackground))
        .task(id: active ? period : nil) {
            if active { await load(period, reset: true) }
        }
        .sheet(isPresented: $showTasks) {
            CalendarTaskSheet(day: day, tasks: localFeed?.unscheduled ?? [],
                              total: localFeed?.unscheduledCount ?? 0, loading: loading, error: localError) { savedDate in
                let savedDay = JapanTime.calendar.startOfDay(for: savedDate)
                let previousPeriod = period
                day = savedDay
                if period == previousPeriod { Task { await load(previousPeriod, reset: false) } }
            }
            .presentationDetents([.medium, .large])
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
            .onDisappear { Task { await load(period, reset: false) } }
        }
        .sheet(item: $displayedEvent) { event in
            NavigationStack {
                List {
                    Text(event.title).font(.headline)
                    LabeledContent("開始", value: event.allDay ? JapanTime.date(event.start) : dateAndTime(event.start))
                    if !event.allDay && event.end.timeIntervalSince(event.start) > 1 {
                        LabeledContent("終了", value: dateAndTime(event.end))
                    }
                }
                .navigationTitle("予定")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { displayedEvent = nil }
                    }
                }
            }
            .presentationDetents([.medium])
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

    private var monthCalendar: some View {
        List {
            DatePicker("日付", selection: Binding(
                get: { day },
                set: { day = JapanTime.calendar.startOfDay(for: $0) }
            ), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            Section(JapanTime.date(day)) {
                if events.isEmpty && !loading && googleError == nil && localError == nil {
                    Text("予定はありません").foregroundStyle(.secondary)
                }
                ForEach(events) { event in
                    Button { displayedEvent = event } label: {
                        LabeledContent(event.title, value: event.timeLabel)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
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
                             end: start.addingTimeInterval(10 * 3600), allDay: false),
                ScheduleItem(id: "week-second", title: "別の日の予定",
                             start: nextDay.addingTimeInterval(9 * 3600),
                             end: nextDay.addingTimeInterval(10 * 3600), allDay: false),
                ScheduleItem(id: "week-all-day", title: "終日の予定",
                             start: nextDay, end: thirdDay, allDay: true)
            ] : [
                ScheduleItem(id: "layout-wide", title: "表示幅を確認する",
                             start: start.addingTimeInterval(9 * 3600),
                             end: start.addingTimeInterval(10 * 3600), allDay: false),
                ScheduleItem(id: "layout-left", title: "重なる予定の一つ目",
                             start: start.addingTimeInterval(10 * 3600),
                             end: start.addingTimeInterval(11 * 3600), allDay: false),
                ScheduleItem(id: "layout-right", title: "重なる予定の二つ目",
                             start: start.addingTimeInterval(10 * 3600 + 900),
                             end: start.addingTimeInterval(11 * 3600), allDay: false)
            ]
            localFeed = nil
            googleError = nil
            localError = nil
            loading = false
            return
        }
        #endif
        if reset {
            googleEvents = []
            localFeed = nil
        }
        googleError = nil
        localError = nil
        let request = UUID()
        requestID = request
        loading = true
        defer { if requestID == request { loading = false } }
        async let google = fetchGoogle(interval)
        async let local = fetchLocal(interval)
        let (googleResult, localResult) = await (google, local)
        guard !Task.isCancelled, period == interval, requestID == request else { return }
        switch googleResult {
        case .success(let items): googleEvents = items
        case .failure(let error): googleError = error.localizedDescription
        }
        switch localResult {
        case .success(let feed): localFeed = feed
        case .failure(let error): localError = "LIFECOREの作業予定を取得できませんでした。\n" + error.localizedDescription
        }
    }

    private func fetchGoogle(_ interval: DateInterval) async -> Result<[ScheduleItem], Error> {
        do {
            let token = CalendarToken.read()
            let items = interval.duration > 86400
                ? try await CalendarConnection.fetch(token: token, interval: interval)
                : try await CalendarConnection.fetch(token: token, now: interval.start)
            return .success(items)
        } catch { return .failure(error) }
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

private struct CalendarTaskSheet: View {
    let day: Date
    let tasks: [TaskPlanning.UnscheduledTask]
    let total: Int
    let loading: Bool
    let error: String?
    let didSave: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTask: TaskPlanning.UnscheduledTask?

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.secondary) }
                else if loading && tasks.isEmpty { ProgressView("タスクを取得中") }
                else if tasks.isEmpty { Text("予定に入れていないタスクはありません").foregroundStyle(.secondary) }
                ForEach(tasks) { task in
                    Button {
                        selectedTask = task
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.summary).foregroundStyle(.primary)
                            if let deadline = task.deadlineDate {
                                Text("期限 " + deadline).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if total > tasks.count {
                    Text("未配置 \(total)件のうち、先頭\(tasks.count)件を表示しています。").font(.footnote)
                }
            }
            .navigationTitle("やること")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedTask) { task in
                // Fetch the schedule revision before the user confirms a change.
                SchedulePlacement(task: task, day: day) { start in
                    didSave(start)
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
        }
    }
}

struct SchedulePlacement: View {
    let task: TaskPlanning.UnscheduledTask
    let didSave: (Date) -> Void

    @State private var start: Date
    @State private var end: Date
    @State private var detail: TaskPlanning.Detail?
    @State private var saving = false
    @State private var error: String?
    @State private var availability: [ScheduleItem]?
    @State private var availabilityDay: Date?
    @State private var availabilityFailed = false

    init(task: TaskPlanning.UnscheduledTask, day: Date, didSave: @escaping (Date) -> Void) {
        self.task = task
        self.didSave = didSave
        let start = JapanTime.calendar.date(byAdding: .hour, value: 9, to: day) ?? day
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(30 * 60))
    }

    var body: some View {
        let day = JapanTime.calendar.startOfDay(for: start)
        Form {
            Section { Text(task.summary) }
            Section {
                DatePicker("開始", selection: $start)
                DatePicker("終了", selection: $end)
            }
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
                            start = slot
                            end = slot.addingTimeInterval(duration)
                        }
                        .disabled(saving)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            if saving { ProgressView("保存中") }
            else if detail == nil, error == nil { ProgressView("タスクを取得中") }
            Button("予定に入れる") { Task { await save() } }
                .disabled(saving || detail?.canSchedule != true || end <= start)
        }
        .navigationTitle("作業予定")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, JapanTime.zone)
        .interactiveDismissDisabled(saving)
        .onChange(of: start) { previous, date in
            let calendar = JapanTime.calendar
            if !calendar.isDate(previous, inSameDayAs: date), calendar.isDate(previous, inSameDayAs: end) {
                end = date.addingTimeInterval(max(60, end.timeIntervalSince(previous)))
            } else if end <= date {
                end = date.addingTimeInterval(30 * 60)
            }
        }
        .task(id: day) { await loadAvailability(day) }
        .task {
            do {
                let loaded = try await TaskPlanning.detail(task.id)
                guard loaded.canSchedule else { throw TaskPlanning.PlanningFailure.taskUpdated }
                if !Task.isCancelled { detail = loaded }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func loadAvailability(_ day: Date) async {
        availability = nil
        availabilityFailed = false
        availabilityDay = day
        do {
            async let google = CalendarConnection.fetch(token: CalendarToken.read(), now: day)
            async let local = TaskPlanning.day(day)
            let (googleItems, localFeed) = try await (google, local)
            try Task.checkCancellation()
            availability = googleItems + localFeed.items.filter { !$0.marker }.compactMap(\.item)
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

    private func save() async {
        guard !saving, let detail, detail.canSchedule else { return }
        saving = true
        error = nil
        let date = start
        defer { saving = false }
        do {
            let update = try TaskPlanning.ScheduleUpdate(revision: detail.scheduleRevision, start: date, end: end)
            try await TaskPlanning.schedule(task.id, update: update)
            didSave(date)
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure { self.detail = nil }
            error = failure.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}
