import SwiftUI
import UniformTypeIdentifiers

struct WeekTimeline: View {
    let days: [Date]
    let selected: Date
    let items: [ScheduleItem]
    let actuals: [CalendarActual]?
    let openDay: (Date) -> Void
    let openEvent: (ScheduleItem) -> Void
    let dropTask: (String, Date) -> Bool
    let eventColor: (ScheduleItem) -> Color
    let updateDropSurface: (CalendarDropSurface) -> Void
    let updateDropViewport: (CGRect) -> Void
    let dragPoint: CGPoint?
    let dragViewport: CGRect
    let previewDrag: (String, CGPoint?, TimeInterval, CalendarDragGrab?) -> Void
    let finishDrag: (String, CGPoint?) -> Void
    @Binding var zoom: CGFloat
    let addAt: (Date) -> Void
    let swipePeriod: (Int) -> Void

    @ScaledMetric(relativeTo: .caption) private var baseHourHeight: CGFloat = 54
    private var hourHeight: CGFloat { baseHourHeight * zoom }
    @ScaledMetric(relativeTo: .caption) private var preferredGutter: CGFloat = 46

    var body: some View {
        let columns = days.map { date in
            let dailyItems = ScheduleItem.today(items, on: date)
            return Column(day: date, allDay: dailyItems.filter(\.allDay),
                          timed: DayTimelineLayout.events(dailyItems, interval: DateInterval(start: date, duration: 86400)))
        }
        let firstHour = min(8, Int(columns.compactMap { $0.timed.first?.start }.min() ?? 480) / 60)
        GeometryReader { viewport in
            let gutter = min(preferredGutter, viewport.size.width * 0.20)
            let width = max(1, (viewport.size.width - gutter) / CGFloat(max(1, columns.count)))
            VStack(spacing: 0) {
                header(columns, gutter: gutter, width: width)
                Divider()
                ScrollViewReader { scroll in
                    ScrollView {
                        grid(columns, gutter: gutter, width: width)
                            .background(CalendarPinchAnchor(zoom: $zoom, swipePeriod: swipePeriod,
                                                            dragPoint: dragPoint, dragViewport: dragViewport))
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { updateDropViewport($0) }
                    .accessibilityIdentifier("calendar-week-scroll")
                    .onChange(of: firstHour, initial: true) { _, hour in
                        scroll.scrollTo(hour, anchor: .top)
                    }
                }
            }
        }
    }

    private struct Column: Identifiable {
        let day: Date
        let allDay: [ScheduleItem]
        let timed: [DayTimelineLayout.Event]
        var id: Date { day }
    }

    private func header(_ columns: [Column], gutter: CGFloat, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter, height: 44)
                ForEach(columns) { column in
                    let calendar = JapanTime.calendar
                    let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
                    let isSelected = calendar.isDate(column.day, inSameDayAs: selected)
                    let isToday = calendar.isDateInToday(column.day)
                    Button { openDay(column.day) } label: {
                        VStack(spacing: 2) {
                            Text(weekdays[calendar.component(.weekday, from: column.day) - 1])
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(String(calendar.component(.day, from: column.day)))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isToday ? Color.white : Color.primary)
                                .frame(minWidth: 25, minHeight: 24)
                                .background(isToday ? Color.accentColor : .clear, in: Capsule())
                        }
                        .frame(width: width, height: 44)
                        .background(isSelected ? Color.accentColor.opacity(0.10) : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(JapanTime.date(column.day))
                    .accessibilityHint("日表示を開く")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            if actuals != nil {
                HStack(spacing: 0) {
                    Color.clear.frame(width: gutter)
                    ForEach(columns) { _ in
                        HStack(spacing: 0) {
                            Text(width >= 56 ? "予定" : "予").frame(width: width / 2)
                            Text(width >= 56 ? "実績" : "実").foregroundStyle(.green).frame(width: width / 2)
                        }
                    }
                }
                .font(.system(size: 9, weight: .semibold))
                .frame(height: 18)
            }
            if columns.contains(where: { !$0.allDay.isEmpty }) {
                Divider()
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        Text("終日")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: gutter)
                            .padding(.vertical, 4)
                        ForEach(columns) { column in
                            VStack(spacing: 2) {
                                ForEach(column.allDay) { item in
                                    Button { openEvent(item) } label: {
                                        ImportantTaskTitle(title: item.calendarDisplayTitle, important: item.calendarImportant,
                                                           completed: item.taskCompleted == true)
                                            .font(.caption2)
                                            .lineLimit(1)
                                            .padding(.vertical, 5)
                                            .padding(.horizontal, 3)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(eventColor(item).opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("week-all-day-" + item.id)
                                }
                            }
                            .padding(.horizontal, 2)
                            .padding(.vertical, 2)
                            .frame(width: width)
                        }
                    }
                }
                .frame(height: CGFloat(min(columns.map { $0.allDay.count }.max() ?? 1, 3)) * 29)
            }
        }
    }

    private func grid(_ columns: [Column], gutter: CGFloat, width: CGFloat) -> some View {
        let gridWidth = width * CGFloat(columns.count)
        return VStack(spacing: 0) {
            ForEach(0..<24) { hour in
                HStack(alignment: .top, spacing: 0) {
                    Text(String(format: "%02d:00", hour))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .padding(.trailing, 4)
                        .frame(width: gutter, alignment: .trailing)
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: gridWidth, height: 0.5)
                }
                .frame(height: hourHeight, alignment: .top)
                .id(hour)
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(columns) { column in
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .fill(Color(uiColor: .separator))
                            .frame(width: 0.5)
                            .allowsHitTesting(false)
                        ForEach(column.timed) { event in
                            let lane = (actuals == nil ? width : width / 2) / CGFloat(event.columns)
                            let height = CGFloat(event.end - event.start) / 60 * hourHeight
                            CalendarEventCard(item: event.item, showsTime: height >= 42 && lane >= 52, compact: true, tint: eventColor(event.item))
                                .frame(width: max(1, lane - 2), height: max(1, height - 2))
                                .modifier(CalendarWorkDrag(item: event.item, openEvent: openEvent,
                                                            previewDrag: previewDrag, finishDrag: finishDrag))
                                .accessibilityHint("予定の詳細を表示")
                                .accessibilityIdentifier("week-event-" + event.item.id)
                            .offset(x: 1 + CGFloat(event.column) * lane, y: CGFloat(event.start) / 60 * hourHeight)
                        }
                        if let actuals {
                            CalendarActualBlocks(records: actuals, day: column.day, width: width / 2, hourHeight: hourHeight)
                                .offset(x: width / 2)
                        }
                        if JapanTime.calendar.isDateInToday(column.day) {
                            TimelineView(.everyMinute) { context in
                                let minute = context.date.timeIntervalSince(column.day) / 60
                                if (0..<1440).contains(minute) {
                                    Rectangle()
                                        .fill(Color.red)
                                        .frame(width: width, height: 1)
                                        .offset(y: CGFloat(minute) / 60 * hourHeight)
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .frame(width: width, height: hourHeight * 24, alignment: .topLeading)
                }
            }
            .padding(.leading, gutter)
        }
        .overlay(alignment: .topLeading) {
            CalendarEmptySlot(slot: { point in
                guard point.x >= gutter, point.x < gutter + gridWidth else { return nil }
                let index = Int((point.x - gutter) / width)
                guard columns.indices.contains(index) else { return nil }
                let left = gutter + CGFloat(index) * width
                let planWidth = actuals == nil ? width : width / 2
                let x = point.x - left
                guard x < planWidth,
                      !CalendarEmptySlot.hasEvent(at: CGPoint(x: x, y: point.y), events: columns[index].timed,
                                                 planWidth: planWidth, hourHeight: hourHeight) else { return nil }
                return CalendarEmptySlot.slot(day: columns[index].day, x: left, y: point.y,
                                              width: planWidth, hourHeight: hourHeight)
            }, add: addAt)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            updateDropSurface(.init(frame: frame, gutter: gutter, columnWidth: width,
                                    hourHeight: hourHeight, days: columns.map(\.day)))
        }
        .contentShape(Rectangle())
        .onDrop(of: [UTType.text], delegate: CalendarTaskDrop { point in
            guard point.x >= gutter, point.x < gutter + gridWidth else { return nil }
            let index = Int((point.x - gutter) / width)
            guard columns.indices.contains(index) else { return nil }
            return CalendarWorkDrag.date(day: columns[index].day, y: point.y, hourHeight: hourHeight)
        } place: { value, date in dropTask(value, date) })
        .padding(.top, 6)
    }
}
