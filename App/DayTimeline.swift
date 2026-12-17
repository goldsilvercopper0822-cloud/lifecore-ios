import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum DayTimelineLayout {
    struct Event: Identifiable {
        let item: ScheduleItem
        let start: Double
        let end: Double
        let column: Int
        let columns: Int

        var id: String { item.id }
    }

    static func initialHour(on day: Date, firstEventMinute: Double?, now: Date = .now) -> Int {
        let calendar = JapanTime.calendar
        if calendar.isDate(day, inSameDayAs: now) {
            return max(0, calendar.component(.hour, from: now) - 1)
        }
        return firstEventMinute.map { max(0, min(23, Int($0 / 60)) - 1) } ?? 8
    }

    static func events(_ items: [ScheduleItem], interval: DateInterval, minimumMinutes: Double = 25) -> [Event] {
        let dayEnd = interval.duration / 60
        let segments = items.filter { !$0.allDay }.compactMap { item -> (ScheduleItem, Double, Double)? in
            guard item.start < interval.end, item.end > interval.start else { return nil }
            let minute = max(0, item.start.timeIntervalSince(interval.start) / 60)
            let end = min(dayEnd, max(minute + minimumMinutes, item.end.timeIntervalSince(interval.start) / 60))
            return (item, minute, end)
        }.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if a.2 != b.2 { return a.2 > b.2 }
            return a.0.id < b.0.id
        }

        var result: [Event] = []
        var group: [(ScheduleItem, Double, Double, Int)] = []
        var columnEnds: [Double] = []
        var groupEnd = 0.0

        func appendGroup() {
            result += group.map {
                Event(item: $0.0, start: $0.1, end: $0.2, column: $0.3, columns: columnEnds.count)
            }
        }

        for (item, start, end) in segments {
            if start >= groupEnd, !group.isEmpty {
                appendGroup()
                group.removeAll(keepingCapacity: true)
                columnEnds.removeAll(keepingCapacity: true)
                groupEnd = 0
            }
            let column = columnEnds.firstIndex(where: { $0 <= start }) ?? columnEnds.count
            if column == columnEnds.count { columnEnds.append(end) }
            else { columnEnds[column] = end }
            groupEnd = max(groupEnd, end)
            group.append((item, start, end, column))
        }
        appendGroup()
        return result
    }
}

struct DayTimeline: View {
    let day: Date
    let items: [ScheduleItem]
    let actuals: [CalendarActual]?
    let scrollRequest: Int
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

    @ScaledMetric(relativeTo: .caption) private var baseHourHeight: CGFloat = 60
    private var hourHeight: CGFloat { baseHourHeight * zoom }
    @ScaledMetric(relativeTo: .caption) private var gutter: CGFloat = 55

    var body: some View {
        let allDay = items.filter(\.allDay)
        let interval = JapanTime.calendar.dateInterval(of: .day, for: day)
        let events = interval.map { DayTimelineLayout.events(items, interval: $0) } ?? []
        let firstEventMinute = JapanTime.calendar.isDateInToday(day) ? nil : events.first?.start
        VStack(spacing: 0) {
            if !allDay.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        Text("終日").font(.caption).foregroundStyle(.secondary)
                        ForEach(allDay) { item in
                            Button { openEvent(item) } label: {
                                ImportantTaskTitle(title: item.calendarDisplayTitle, important: item.calendarImportant,
                                                   completed: item.taskCompleted == true)
                            }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .tint(eventColor(item))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
                Divider()
            }
            GeometryReader { viewport in
                ScrollViewReader { scroll in
                    timeline(events: events, width: viewport.size.width)
                        .onChange(of: firstEventMinute, initial: true) { _, minute in
                            scroll.scrollTo(initialHour(firstEventMinute: minute), anchor: .top)
                        }
                        .onChange(of: scrollRequest) { _, _ in
                            scroll.scrollTo(initialHour(firstEventMinute: firstEventMinute), anchor: .top)
                        }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func initialHour(firstEventMinute: Double?) -> Int {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
            return 8
        }
        #endif
        return DayTimelineLayout.initialHour(on: day, firstEventMinute: firstEventMinute)
    }

    private func timeline(events: [DayTimelineLayout.Event], width: CGFloat) -> some View {
        VStack(spacing: 0) {
            if actuals != nil {
                HStack(spacing: 0) {
                    Color.clear.frame(width: gutter + 8)
                    Text("予定").frame(width: max(1, width - gutter - 20) / 2)
                    Text("実績").foregroundStyle(.green).frame(width: max(1, width - gutter - 20) / 2)
                }
                .font(.caption.weight(.semibold))
                .frame(height: 22)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<24) { hour in
                        HStack(alignment: .top, spacing: 6) {
                            Text(String(format: "%02d:00", hour))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: gutter, alignment: .trailing)
                                .accessibilityIdentifier("calendar-hour-\(hour)")
                            Rectangle()
                                .fill(Color(uiColor: .separator))
                                .frame(height: 0.5)
                                .frame(maxWidth: .infinity)
                        }
                        .frame(width: width - 8, height: hourHeight, alignment: .topLeading)
                        .id(hour)
                    }
                }
                .frame(width: width - 8, alignment: .leading)
                .overlay(alignment: .topLeading) {
                    let usableWidth = max(1, width - gutter - 20)
                    ZStack(alignment: .topLeading) {
                        let planWidth = actuals == nil ? usableWidth : usableWidth / 2
                        ForEach(events) { event in
                            let width = planWidth / CGFloat(event.columns)
                            let height = CGFloat(event.end - event.start) / 60 * hourHeight
                            CalendarEventCard(item: event.item, showsTime: height >= 42, tint: eventColor(event.item))
                                .frame(width: max(1, width - 3), height: max(1, height - 2))
                                .modifier(CalendarWorkDrag(item: event.item, openEvent: openEvent,
                                                            previewDrag: previewDrag, finishDrag: finishDrag))
                                .accessibilityHint("予定の詳細を表示")
                                .accessibilityIdentifier("calendar-event-" + event.item.id)
                            .offset(x: gutter + 8 + CGFloat(event.column) * width,
                                    y: CGFloat(event.start) / 60 * hourHeight)
                        }
                        if let actuals {
                            CalendarActualBlocks(records: actuals, day: day, width: planWidth, hourHeight: hourHeight)
                                .offset(x: gutter + 8 + planWidth)
                        }
                        if JapanTime.calendar.isDateInToday(day) {
                            currentTimeLine(width: usableWidth)
                        }
                    }
                    .frame(width: width - 8, height: hourHeight * 24, alignment: .topLeading)
                }
                .overlay(alignment: .topLeading) {
                    let left = gutter + 8
                    let available = max(1, width - gutter - 20)
                    let planWidth = actuals == nil ? available : available / 2
                    CalendarEmptySlot(slot: { point in
                        let x = point.x - left
                        guard x >= 0, x < planWidth,
                              !CalendarEmptySlot.hasEvent(at: CGPoint(x: x, y: point.y), events: events,
                                                         planWidth: planWidth, hourHeight: hourHeight) else { return nil }
                        return CalendarEmptySlot.slot(day: day, x: left, y: point.y,
                                                      width: planWidth, hourHeight: hourHeight)
                    }, add: addAt)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    updateDropSurface(.init(frame: frame, gutter: gutter + 8,
                                            columnWidth: max(1, width - gutter - 20),
                                            hourHeight: hourHeight, days: [day]))
                }
                .contentShape(Rectangle())
                .onDrop(of: [UTType.text], delegate: CalendarTaskDrop { point in
                    guard point.x >= gutter + 8,
                          let date = CalendarWorkDrag.date(day: day, y: point.y, hourHeight: hourHeight)
                    else { return nil }
                    return date
                } place: { value, date in dropTask(value, date) })
                .padding(.top, 6)
                .padding(.trailing, 8)
                .background(CalendarPinchAnchor(zoom: $zoom, swipePeriod: swipePeriod,
                                                            dragPoint: dragPoint, dragViewport: dragViewport))
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { updateDropViewport($0) }
            .accessibilityIdentifier("calendar-day-scroll")
        }
    }

    private func currentTimeLine(width: CGFloat) -> some View {
        TimelineView(.everyMinute) { context in
            let minute = context.date.timeIntervalSince(JapanTime.calendar.startOfDay(for: day)) / 60
            if minute >= 0 && minute < 24 * 60 {
                HStack(spacing: 0) {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Rectangle().fill(.red).frame(height: 1)
                }
                .frame(width: width, height: 7)
                .offset(x: gutter + 8, y: CGFloat(minute) / 60 * hourHeight - 3)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CalendarEventCard: View {
    let item: ScheduleItem
    let showsTime: Bool
    var compact = false
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ImportantTaskTitle(title: item.calendarDisplayTitle, important: item.calendarImportant,
                               completed: item.taskCompleted == true)
                .font((compact ? Font.caption2 : .caption).weight(.semibold)).lineLimit(showsTime ? 2 : 1)
            if showsTime {
                HStack(spacing: 4) {
                    Text(item.timeLabel)
                    if let source = item.calendarSource {
                        Image(systemName: source.icon).accessibilityLabel(source.title)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, compact ? 4 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 3)
        .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: compact ? 2 : 3)
        }
        .clipped()
    }
}

struct CalendarDragGrab {
    let location: CGPoint
    let scheduledStart: Date
}

struct CalendarDragTarget: ViewModifier {
    let title: String
    let payload: String
    let duration: TimeInterval
    let open: () -> Void
    let previewDrag: (String, CGPoint?, TimeInterval, CalendarDragGrab?) -> Void
    let finishDrag: (String, CGPoint?) -> Void
    var scheduledStart: Date? = nil

    func body(content: Content) -> some View {
        content
            .overlay {
                CalendarItemPress(open: open, move: { origin, point in
                    let grab = scheduledStart.map { CalendarDragGrab(location: origin, scheduledStart: $0) }
                    previewDrag(title, point, duration, grab)
                }, finish: { finishDrag(payload, $0) })
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
    }
}

struct CalendarWorkDrag: ViewModifier {
    let item: ScheduleItem
    let openEvent: (ScheduleItem) -> Void
    let previewDrag: (String, CGPoint?, TimeInterval, CalendarDragGrab?) -> Void
    let finishDrag: (String, CGPoint?) -> Void

    func body(content: Content) -> some View {
        if item.taskCompleted != true && (Self.taskID(item) != nil || GoogleCalendarMove.canOffer(item)) {
            content.modifier(CalendarDragTarget(title: item.title, payload: "lifecore-calendar-move:" + item.id,
                duration: item.end.timeIntervalSince(item.start), open: { openEvent(item) },
                previewDrag: previewDrag, finishDrag: finishDrag, scheduledStart: item.start))
        } else {
            // A SwiftUI button can extend its hit area into the next empty quarter hour.
            // Share the same bounds and tap/scroll arbitration as movable cards.
            content
                .contentShape(Rectangle())
                .overlay {
                    CalendarItemPress(open: { openEvent(item) }, move: { _, _ in }, finish: { _ in },
                                      allowsMove: false)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { openEvent(item) }
        }
    }

    static func taskID(_ item: ScheduleItem) -> Int? {
        guard item.isDeadline != true else { return nil }
        let prefix = "lifecore-task-"
        guard !item.allDay, item.end.timeIntervalSince(item.start) > 1,
              item.id.hasPrefix(prefix) else { return nil }
        return Int(item.id.dropFirst(prefix.count))
    }

    static func date(day: Date, y: CGFloat, hourHeight: CGFloat) -> Date? {
        guard y >= 0, y < 24 * hourHeight else { return nil }
        let minute = Int(y / hourHeight * 4) * 15
        return JapanTime.calendar.startOfDay(for: day).addingTimeInterval(Double(minute * 60))
    }
}

/// Lets the surrounding scroll view or list handle quick swipes while keeping press-and-drag.
private struct CalendarItemPress: UIViewRepresentable {
    let open: () -> Void
    let move: (CGPoint, CGPoint) -> Void
    let finish: (CGPoint?) -> Void

    var allowsMove = true

    func makeUIView(context: Context) -> TouchView { TouchView(allowsMove: allowsMove) }

    func updateUIView(_ view: TouchView, context: Context) {
        view.open = open
        view.move = move
        view.finish = finish
    }

    final class TouchView: UIView, UIGestureRecognizerDelegate {
        var open: (() -> Void)?
        var move: ((CGPoint, CGPoint) -> Void)?
        var finish: ((CGPoint?) -> Void)?
        private var origin: CGPoint?
        private var moving = false

        init(allowsMove: Bool) {
            super.init(frame: .zero)
            isMultipleTouchEnabled = true
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.delegate = self
            addGestureRecognizer(tap)
            guard allowsMove else { return }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            hold.minimumPressDuration = 0.4
            hold.allowableMovement = 10
            hold.numberOfTouchesRequired = 1
            hold.delegate = self
            addGestureRecognizer(hold)

            tap.require(toFail: hold)
        }

        required init?(coder: NSCoder) { nil }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            bounds.contains(touch.location(in: self))
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil, moving {
                let finish = finish
                reset()
                DispatchQueue.main.async { finish?(nil) }
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer
        }

        @objc private func tapped() { open?() }

        @objc private func held(_ hold: UILongPressGestureRecognizer) {
            let point = hold.location(in: window)
            switch hold.state {
            case .began:
                origin = point
            case .changed:
                guard hold.numberOfTouches == 1 else {
                    end(at: nil)
                    return
                }
                guard let origin, moving || hypot(point.x - origin.x, point.y - origin.y) >= 4 else { return }
                moving = true
                move?(origin, point)
            case .ended:
                end(at: point)
            case .cancelled, .failed:
                end(at: nil)
            default:
                break
            }
        }

        private func end(at point: CGPoint?) {
            let wasMoving = moving
            reset()
            if wasMoving { finish?(point) }
        }

        private func reset() {
            origin = nil
            moving = false
        }
    }
}

struct CalendarTaskDrop: DropDelegate {
    let dateAt: (CGPoint) -> Date?
    let place: (String, Date) -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        dateAt(info.location) != nil && info.hasItemsConforming(to: [UTType.text])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: dateAt(info.location) == nil ? .cancel : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let date = dateAt(info.location),
              let provider = info.itemProviders(for: [UTType.text]).first,
              provider.canLoadObject(ofClass: NSString.self) else { return false }
        provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let value = value as? String else { return }
            Task { @MainActor in
                _ = place(value, date)
            }
        }
        return true
    }
}

struct CalendarDropSurface {
    let frame: CGRect
    let gutter: CGFloat
    let columnWidth: CGFloat
    let hourHeight: CGFloat
    let days: [Date]

    private func column(at point: CGPoint) -> Int? {
        let x = point.x - frame.minX - gutter
        guard frame.contains(point), x >= 0, columnWidth > 0 else { return nil }
        let index = Int(x / columnWidth)
        return days.indices.contains(index) ? index : nil
    }

    func verticalGrabOffset(for grab: CalendarDragGrab) -> CGFloat {
        guard let index = column(at: grab.location), hourHeight > 0 else { return 0 }
        let day = JapanTime.calendar.startOfDay(for: days[index])
        let minute = max(0, Int(grab.scheduledStart.timeIntervalSince(day) / 60))
        let cardTop = frame.minY + CGFloat(minute) / 60 * hourHeight
        return max(0, grab.location.y - cardTop)
    }

    func date(at point: CGPoint, verticalGrabOffset: CGFloat = 0) -> Date? {
        guard let index = column(at: point), hourHeight > 0 else { return nil }
        let y = max(0, point.y - frame.minY - verticalGrabOffset)
        return CalendarWorkDrag.date(day: days[index], y: y, hourHeight: hourHeight)
    }
}

struct CalendarEmptySlot: View {
    struct Slot {
        let start: Date
        let frame: CGRect
    }

    let slot: (CGPoint) -> Slot?
    let add: (Date) -> Void
    @State private var pressed: Slot?

    static func slot(day: Date, x: CGFloat, y: CGFloat, width: CGFloat, hourHeight: CGFloat) -> Slot? {
        guard let start = CalendarWorkDrag.date(day: day, y: y, hourHeight: hourHeight) else { return nil }
        let top = CGFloat(start.timeIntervalSince(JapanTime.calendar.startOfDay(for: day)) / 3600) * hourHeight
        let duration = CGFloat(TaskPlanning.defaultPlacementDuration / 3600) * hourHeight
        let frame = CGRect(x: x + 2, y: top, width: max(1, width - 4),
                           height: min(duration, 24 * hourHeight - top))
        return Slot(start: start, frame: frame)
    }

    static func hasEvent(at point: CGPoint, events: [DayTimelineLayout.Event], planWidth: CGFloat,
                         hourHeight: CGFloat) -> Bool {
        events.contains { event in
            let laneWidth = planWidth / CGFloat(event.columns)
            let top = CGFloat(event.start / 60) * hourHeight
            let bottom = CGFloat(event.end / 60) * hourHeight
            let left = CGFloat(event.column) * laneWidth
            return point.x >= left && point.x < left + laneWidth && point.y >= top && point.y < bottom
        }
    }

    var body: some View {
        EmptySlotPress(canStart: { slot($0) != nil }) { point, finished in
            let selected = point.flatMap(slot)
            pressed = finished ? nil : selected
            if finished, let selected { add(selected.start) }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let pressed {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(.blue.opacity(0.22))
                        .overlay {
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        }
                        .overlay(alignment: .topLeading) {
                            Text(JapanTime.clock(pressed.start)).font(.caption2.monospacedDigit())
                                .lineLimit(1).padding(3)
                        }
                        .frame(width: pressed.frame.width, height: pressed.frame.height)
                        .offset(x: pressed.frame.minX, y: pressed.frame.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// Accept only empty cells. The parent scroll view still handles swipes and zoom.
private struct EmptySlotPress: UIViewRepresentable {
    let canStart: (CGPoint) -> Bool
    let update: (CGPoint?, Bool) -> Void

    func makeUIView(context: Context) -> PressView { PressView() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PressView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateUIView(_ view: PressView, context: Context) {
        view.canStart = canStart
        view.update = update
    }

    final class PressView: UIView, UIGestureRecognizerDelegate {
        var canStart: ((CGPoint) -> Bool)?
        var update: ((CGPoint?, Bool) -> Void)?
        private var initialPoint: CGPoint?
        private let tolerance: CGFloat = 10

        private lazy var press: UILongPressGestureRecognizer = {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
            press.minimumPressDuration = 0.45
            press.allowableMovement = tolerance
            press.cancelsTouchesInView = true
            press.delegate = self
            return press
        }()

        init() {
            super.init(frame: .zero)
            addGestureRecognizer(press)
        }

        required init?(coder: NSCoder) { nil }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            #if DEBUG
            if event != nil && ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
                NSLog("CalendarSlot test hit %@ in %@ accepted %d", NSStringFromCGPoint(point),
                      NSStringFromCGRect(convert(bounds, to: nil)), canStart?(point) == true ? 1 : 0)
            }
            #endif
            return bounds.contains(point) && canStart?(point) == true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            guard bounds.contains(point), canStart?(point) == true else { return false }
            initialPoint = point
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer
        }

        @objc private func handlePress(_ press: UILongPressGestureRecognizer) {
            let point = press.location(in: self)
            #if DEBUG
            if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
                NSLog("CalendarSlot test state %ld at %@", press.state.rawValue, NSStringFromCGPoint(point))
            }
            #endif
            switch press.state {
            case .began:
                guard let initialPoint else { return }
                update?(initialPoint, false)
            case .changed, .ended:
                if let initialPoint, hypot(point.x - initialPoint.x, point.y - initialPoint.y) <= tolerance {
                    if press.state == .ended {
                        self.initialPoint = nil
                        update?(initialPoint, true)
                    }
                } else {
                    initialPoint = nil
                    update?(nil, false)
                }
            case .cancelled, .failed:
                initialPoint = nil
                update?(nil, false)
            default:
                break
            }
        }
    }
}

struct CalendarActualBlocks: View {
    let records: [CalendarActual]
    let day: Date
    let width: CGFloat
    let hourHeight: CGFloat

    var body: some View {
        let start = JapanTime.calendar.startOfDay(for: day)
        let events = DayTimelineLayout.events(records.compactMap(\.item),
            interval: DateInterval(start: start, duration: 86400), minimumMinutes: 0)
        let durations = Dictionary(records.map { ($0.id, $0.duration) }, uniquingKeysWith: { first, _ in first })
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 1)
                .accessibilityHidden(true)
            ForEach(events) { event in
                let lane = width / CGFloat(event.columns)
                let height = max(3, CGFloat(event.end - event.start) / 60 * hourHeight)
                VStack(alignment: .leading, spacing: 1) {
                    if height >= 16 {
                        Text(durations[event.item.id] ?? "").font(.caption2.weight(.semibold)).lineLimit(1)
                    }
                    if height >= 31 {
                        Text(event.item.title).font(.caption2).lineLimit(1)
                    }
                }
                .padding(.horizontal, 3)
                .frame(width: max(1, lane - 2), height: height, alignment: .topLeading)
                .foregroundStyle(.green)
                .background(.green.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1).fill(.green).frame(width: 2)
                }
                .clipped()
                .accessibilityLabel("実績、\(event.item.title)、\(event.item.timeLabel)、\(durations[event.item.id] ?? "")")
                .offset(x: CGFloat(event.column) * lane + 1, y: CGFloat(event.start) / 60 * hourHeight)
            }
        }
        .frame(width: width, height: hourHeight * 24, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
