import XCTest
import JavaScriptCore
import WebKit
@testable import LIFECORE

final class LIFECORETests: XCTestCase {
    @MainActor
    func testBundledTravelEngineUsesBothDirectionsAndRespectsSavedLegs() throws {
        let engine = try XCTUnwrap(Bundle.main.url(forResource: "CalendarRouteEngine", withExtension: "js"))
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript(try String(contentsOf: engine, encoding: .utf8))
        XCTAssertNil(js.exception)
        let result = js.evaluateScript("""
        (function(){
            const at = Date.now()+86400000;
            const visit = {id:'demo',from:at,to:at+3600000,summary:'対面',location:'新宿駅'};
            const state = {origin:'東京駅',enabled:true,legs:{}};
            const first = RouteKit.project([visit],state);
            if(first.length!==2 || !first.every(x=>x.auto)) return false;
            for(const leg of first)state.legs[leg.key]={signature:leg.signature,minutes:40};
            const next = RouteKit.project([visit],state);
            return next.length===2 && next.every(x=>x.minutes===40 && !x.auto)
                && next[0].end===at && next[1].start===at+3600000
                && RouteKit.project([{...visit,summary:'オンライン会議'}],state).length===0;
        })()
        """)
        XCTAssertNil(js.exception)
        XCTAssertTrue(result?.toBool() == true)
    }

    @MainActor
    func testLongPressKeepsTheSelectedWeekColumnAndQuarterHour() throws {
        let day = try XCTUnwrap(JapanTime.day("2026-12-17"))
        let other = day.addingTimeInterval(86400)
        for height: CGFloat in [40, 60, 120] {
            let slot = try XCTUnwrap(CalendarEmptySlot.slot(day: other, x: 10, y: height * 15.625,
                                                            width: 90, hourHeight: height))
            let selected = CalendarEventSlot(day: day, proposedStart: slot.start)
            XCTAssertEqual(selected.start, other.addingTimeInterval(930 * 60))
            XCTAssertEqual(selected.end, other.addingTimeInterval(960 * 60))
            let toolbar = CalendarEventSlot(day: day, proposedStart: nil)
            XCTAssertEqual(toolbar.start, day.addingTimeInterval(9 * 3600))
            XCTAssertEqual(toolbar.end, day.addingTimeInterval(10 * 3600))
            XCTAssertNotEqual(selected.id, CalendarEventSlot(day: day, proposedStart: slot.start).id)
        }
    }

    @MainActor
    func testDurationSelectionKeepsStartAndRollsIntoTomorrow() throws {
        let day = try XCTUnwrap(JapanTime.day("2026-12-17"))
        let start = day.addingTimeInterval(1425 * 60)
        XCTAssertEqual(CalendarDurationPicker.presets, [15, 30, 60, 90])
        for value in CalendarDurationPicker.presets + [1, 95] {
            let finish = try XCTUnwrap(CalendarDurationPicker.finish(from: start, minutes: value))
            XCTAssertEqual(finish.timeIntervalSince(start), Double(value * 60))
            XCTAssertEqual(JapanTime.dayString(finish), value < 15 ? "2026-12-17" : "2026-12-18")
        }
        XCTAssertNil(CalendarDurationPicker.finish(from: start, minutes: 0))
    }

    func testHomeLinksScheduleByTaskIDAndExcludesDeadlineMarkers() throws {
        let start = try XCTUnwrap(JapanTime.day("2026-12-06"))
        let slot = ScheduleItem(id: "task", title: "同名", start: start,
                                end: start.addingTimeInterval(1800), allDay: false, linkedTaskID: 42)
        let unrelated = ScheduleItem(id: "event", title: slot.title, start: start, end: slot.end, allDay: false)
        var deadline = slot
        deadline.isDeadline = true

        XCTAssertEqual([slot, unrelated, deadline].compactMap(HomeData.taskScheduleID), [42])
        XCTAssertNil(HomeData.scheduleLabel(for: []))
        XCTAssertEqual(HomeData.scheduleLabel(for: [slot]), JapanTime.clock(start) + "〜" + JapanTime.clock(slot.end))
    }

    func testCalendarNamedAlarms() throws {
        let start = Date(timeIntervalSince1970: 1800000000)
        func plan(_ rule: EventAlarmRule, _ text: String, _ seconds: Double = 7200) -> [CalendarSignal] {
            rule.alerts(key: "planner-demo", title: text, start: start, location: "", now: start.addingTimeInterval(-seconds))
        }
        XCTAssertEqual(plan(.init(), "対面ミーティング").map { $0.date.timeIntervalSince(start) }.sorted(), [-3600,-300,0])
        XCTAssertEqual(plan(.init(), "オンライン会議", 120).map(\.title), ["オンライン会議 ｜ 開始"])
        XCTAssertTrue(plan(.init(before: false, at: false), "打ち合わせ").isEmpty)
        XCTAssertEqual(plan(.init(onsite: true), "昼食").map(\.title), ["昼食 ｜ 外出準備"])
        XCTAssertTrue(plan(.init(), "読書").isEmpty)
    }

    func testCalendarTaskFiltersSortAcrossFeedsAndKeepDateOnlyTasksThroughTheDueDay() throws {
        let today = try XCTUnwrap(JapanTime.day("2026-12-06"))
        let now = today.addingTimeInterval(14 * 3600)
        let unplaced: [TaskPlanning.UnscheduledTask] = [
            .init(taskId: 1, summary: "通常タスク", deadlineDate: nil),
            .init(taskId: 2, summary: "今日が期限", deadlineDate: "2026-12-06"),
            .init(taskId: 3, summary: "終了した時刻が期限", deadlineDate: "2026-12-06",
                  deadlineAt: "2026-12-06T04:59:00Z"),
            .init(taskId: 4, summary: "動画チェック", deadlineDate: nil),
            .init(taskId: 5, summary: "動画チェック（配置済み）", deadlineDate: nil)
        ]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let listed = try decoder.decode([ServerTask].self, from: Data("""
        [
          {"id":4,"title":"動画チェック"},
          {"id":6,"title":"社内確認・受領確認","due_day":"2026-12-05"},
          {"id":7,"title":"３日後","due_day":"2026-12-09"},
          {"id":8,"title":"４日後","due_day":"2026-12-10"}
        ]
        """.utf8))
        func choices(_ filter: TaskPlanning.CalendarTaskFilter) -> [TaskPlanning.CalendarTaskChoice] {
            TaskPlanning.calendarTaskChoices(unplaced, listed: listed, pastEvents: [], hidden: [5],
                                             filter: filter, now: now)
        }

        XCTAssertEqual(choices(.active).map(\.id), [6, 3, 2, 7, 4, 8, 1])
        XCTAssertEqual(choices(.videoReview).map(\.id), [6, 4])
        XCTAssertEqual(choices(.overdue).map(\.id), [6, 3])
        XCTAssertEqual(choices(.dueSoon).map(\.id), [2, 7])
        XCTAssertEqual(choices(.videoReview).map(\.allowsRescheduling), [true, false])
    }

    func testCalendarTaskPickerHidesWaitingTasksUntilTheirFilterIsSelected() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let feed = try decoder.decode(TaskPlanning.DayFeed.self, from: Data("""
        {
          "items":[{"id":"task-4","summary":"以前の予定","start":{"date":"2026-12-06"},"end":{"date":"2026-12-07"},
                    "marker":false,"task_id":4,"work_state":"waiting"}],
          "unscheduled":[{"task_id":1,"summary":"動画チェック","deadline_date":"2026-12-07","work_state":"waiting"},
                         {"task_id":2,"summary":"古い形式"},
                         {"task_id":3,"summary":"通常のタスク","work_state":"in_progress"}],
          "unscheduled_count":3
        }
        """.utf8))
        let listed = try decoder.decode([ServerTask].self, from: Data("""
        [
          {"id":2,"title":"古い形式","effective_work_state":"waiting"},
          {"id":5,"title":"一覧由来","effective_work_state":"waiting"}
        ]
        """.utf8))
        let now = try XCTUnwrap(JapanTime.day("2026-12-08"))
        func ids(_ filter: TaskPlanning.CalendarTaskFilter) -> [Int] {
            TaskPlanning.calendarTaskChoices(feed.unscheduled, listed: listed, pastEvents: feed.items,
                                             hidden: [], filter: filter, now: now).map(\.id)
        }
        XCTAssertEqual(ids(.active), [3])
        XCTAssertEqual(ids(.videoReview), [])
        XCTAssertEqual(ids(.overdue), [])
        XCTAssertEqual(Set(ids(.waiting)), Set([1, 2, 4, 5]))
    }

    func testTaskDetailsDecodeTheWorkRevisionAndImportanceIDFromTheServer() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let snapshot = try decoder.decode(SavedTaskEditor.Snapshot.self, from: Data("""
        {"task":{"id":42,"title":"確認","approved":true,"effective_work_state":"in_progress","work_revision":7},
         "plan":{"priority":"未設定","category":"","project":""},
         "description":"","signature":"fixture","restore_validation_only":false}
        """.utf8))
        let importance = try decoder.decode(QuickImportantButton.Importance.self,
                                            from: Data(#"{"task_id":42,"important":true,"revision":3}"#.utf8))
        XCTAssertEqual(snapshot.task.workRevision, 7)
        XCTAssertEqual(importance.taskId, snapshot.task.id)
        XCTAssertTrue(importance.important)
    }

    func testTaskStateEditsSendOnlyTheNotesForTheSelectedState() throws {
        let date = try XCTUnwrap(JapanTime.day("2026-12-08"))
        var draft = TaskWorkStateDraft(state: .waiting, reason: "確認依頼", person: "担当者",
                                       hasReviewDate: true, reviewDate: date)
        let waiting = draft.update(revision: 7)
        XCTAssertEqual(waiting.expectedRevision, 7)
        XCTAssertEqual(waiting.waitingFor, "担当者")
        XCTAssertEqual(waiting.followUpDate, "2026-12-08")
        XCTAssertNil(waiting.holdReason)

        draft.state = .onHold
        let held = draft.update(revision: 8)
        XCTAssertNil(held.waitingFor)
        XCTAssertNil(held.followUpDate)
        XCTAssertEqual(held.holdReason, "確認依頼")
        XCTAssertEqual(held.reviewDate, "2026-12-08")
    }

    func testCalendarTaskPickerIncludesOpenListTasksWithoutDuplicates() throws {
        let unplaced = TaskPlanning.UnscheduledTask(taskId: 1, summary: "未配置", deadlineDate: nil)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let data = Data("""
        [
          {"id":1,"title":"未配置","effective_work_state":"not_started"},
          {"id":2,"title":"予定済み","effective_work_state":"in_progress","priority":"高","due_day":"2026-12-04"},
          {"id":2,"title":"予定済み","effective_work_state":"in_progress"},
          {"id":3,"title":"完了済み","effective_work_state":"completed"}
        ]
        """.utf8)
        let tasks = try decoder.decode([ServerTask].self, from: data)
        let additional = TaskPlanning.additionalCalendarTasks(tasks, excluding: [unplaced.id])
        XCTAssertEqual(additional.map(\.id), [2])
        XCTAssertEqual(additional.first?.priority, "高")
        XCTAssertEqual(additional.first?.deadlineDate, "2026-12-04")
    }

    func testCalendarPickerReturnsAnUnfinishedTaskAtTheEndOfItsScheduledTime() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(TaskPlanning.DayFeed.Event.self, from: Data("""
        {"id":"work-27","summary":"【重要】確認","start":{"dateTime":"2026-12-04T15:00:00+09:00"},
         "end":{"dateTime":"2026-12-04T15:30:00+09:00"},"marker":false,"task_id":27,"completed":false}
        """.utf8))
        let item = try XCTUnwrap(event.item)
        var deadline = item
        deadline.isDeadline = true
        let ends = TaskPlanning.calendarScheduleEnds(tasks: [], events: [item, deadline], saved: [:])
        XCTAssertTrue(TaskPlanning.hiddenCalendarTasks(ends: ends, completed: [], at: item.start).contains(27))
        let atEnd = TaskPlanning.hiddenCalendarTasks(ends: ends, completed: [], at: item.end)
        XCTAssertEqual(TaskPlanning.additionalCalendarTasks([], pastEvents: [event, event], excluding: atEnd).map(\.id), [27])
        let completed = TaskPlanning.hiddenCalendarTasks(ends: ends, completed: [27], at: item.end)
        XCTAssertTrue(TaskPlanning.additionalCalendarTasks([], pastEvents: [event], excluding: completed).isEmpty)
        XCTAssertEqual(item.taskCompleted, false)
        var finished = event
        finished.completed = true
        XCTAssertEqual(finished.item?.taskCompleted, true)
        XCTAssertTrue(item.calendarImportant)
        XCTAssertEqual(item.calendarDisplayTitle, "確認")
        XCTAssertEqual(item.calendarTitle, "【重要】確認")
    }

    @MainActor
    func testOnlyStandaloneEditableEventsUseTheEventNameEditor() {
        let start = Date(timeIntervalSince1970: 1_000)
        var event = ScheduleItem(id: "planner-27", title: "予定", start: start,
                                 end: start.addingTimeInterval(1800), allDay: false)
        XCTAssertFalse(CalendarEventNameEditor.canRename(event))
        event.plannerEventId = "27"
        event.fixedPlannerTitleEdit = .init(revision: 2, sourceHash: "projection")
        XCTAssertTrue(CalendarEventNameEditor.canRename(event))
        event.linkedTaskID = 27
        XCTAssertFalse(CalendarEventNameEditor.canRename(event))
    }

    @MainActor
    func testCalendarDropKeepsTheOriginalPointInsideTheEvent() throws {
        let day = try XCTUnwrap(JapanTime.day("2026-12-05"))
        let tomorrow = day.addingTimeInterval(86_400)
        let event = day.addingTimeInterval(10 * 3600)
        let surface = CalendarDropSurface(frame: CGRect(x: 0, y: 50, width: 240, height: 1440),
                                          gutter: 40, columnWidth: 100, hourHeight: 60, days: [day, tomorrow])
        // Grab 45 minutes below the event's top and move the finger to 12:45 in the next column.
        let offset = surface.verticalGrabOffset(for: .init(location: CGPoint(x: 80, y: 695), scheduledStart: event))
        XCTAssertEqual(offset, 45)
        let point = CGPoint(x: 180, y: 815)
        XCTAssertEqual(surface.date(at: point, verticalGrabOffset: offset), tomorrow.addingTimeInterval(12 * 3600))
        XCTAssertEqual(surface.date(at: point), tomorrow.addingTimeInterval(12.75 * 3600))
        XCTAssertNil(surface.date(at: CGPoint(x: 20, y: 815), verticalGrabOffset: offset))
        let scrolled = CalendarDropSurface(frame: CGRect(x: 0, y: -10, width: 240, height: 1440),
                                           gutter: 40, columnWidth: 100, hourHeight: 60, days: [day, tomorrow])
        XCTAssertEqual(scrolled.date(at: point, verticalGrabOffset: offset), tomorrow.addingTimeInterval(13 * 3600))
    }

    @MainActor
    func testOnlyExplicitHistoricalFixedEditsCanUseAPastTimeRange() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let start = now.addingTimeInterval(-3600)
        let end = now.addingTimeInterval(-1800)
        var event = ScheduleItem(id: "planner-fixed", title: "固定予定", start: start, end: end, allDay: false)
        event.plannerEventId = "fixed"
        event.fixedPlannerEdit = .init(revision: 2, sourceHash: "snapshot")
        XCTAssertFalse(GoogleCalendarMove.canOffer(event, now: now))
        event.fixedPlannerEdit?.pastTimeCorrection = true
        XCTAssertTrue(GoogleCalendarMove.canOffer(event, now: now))
        XCTAssertFalse(GoogleCalendarMove.canOffer(event, now: start))
        event.fixedPlannerEdit = nil
        XCTAssertFalse(GoogleCalendarMove.canOffer(event, now: now))
        XCTAssertFalse(GoogleCalendarMove.validFixedRange(start: start, end: end, allowsPast: false, now: now))
        XCTAssertTrue(GoogleCalendarMove.validFixedRange(start: start, end: end, allowsPast: true, now: now))
        XCTAssertFalse(GoogleCalendarMove.validFixedRange(start: end, end: start, allowsPast: true, now: now))
        let tooFar = start.addingTimeInterval(15 * 86_400)
        XCTAssertFalse(GoogleCalendarMove.validFixedRange(start: start, end: tooFar, allowsPast: true, now: now))
        let legacy = try JSONDecoder().decode(ScheduleItem.FixedPlannerEdit.self,
                                              from: Data(#"{"revision":2,"sourceHash":"snapshot"}"#.utf8))
        XCTAssertNil(legacy.pastTimeCorrection)
    }

    @MainActor
    func testCalendarReschedulingRequiresAnExplicitEntryPoint() {
        let scheduled = TaskPlanning.Detail(id: 1, approved: true, effectiveWorkState: "in_progress",
                                            scheduleMode: "timed", scheduleRevision: 2,
                                            scheduleAt: "2026-12-04T09:00:00+09:00",
                                            scheduleEndAt: "2026-12-04T10:00:00+09:00")
        let completed = TaskPlanning.Detail(id: 2, approved: true, effectiveWorkState: "completed",
                                            scheduleMode: "all_day", scheduleRevision: 2,
                                            scheduleAt: nil, scheduleEndAt: nil)
        XCTAssertFalse(SchedulePlacement.canSave(scheduled, original: nil))
        XCTAssertTrue(SchedulePlacement.canSave(scheduled, original: nil, allowsRescheduling: true))
        XCTAssertFalse(SchedulePlacement.canSave(completed, original: nil, allowsRescheduling: true))
    }

    @MainActor
    func testGoalSyncPreservesBothDevicesReportsAndUsesTheLatestCriteria() throws {
        let sharedReport = GoalReportsScreen.Report(day: "2026-11-26", isPlan: false,
                                                    attempt: "初回の確認", result: "", next: "")
        let offlineReport = GoalReportsScreen.Report(day: "2026-11-27", isPlan: false,
                                                     attempt: "端末で追加", result: "", next: "")
        let local = GoalReportsScreen.Goal(title: "確認を改善", reports: [sharedReport, offlineReport])
        var remote = local
        remote.criteria = "当日中に確認を終える"
        remote.editedAt = Date(timeIntervalSince1970: 1)
        remote.reports = [sharedReport]

        let merged = GoalReportsScreen.mergeGoals([local], [remote])
        let goal = try XCTUnwrap(merged.first)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(goal.criteria, remote.criteria)
        XCTAssertEqual(goal.reports.map(\.id), [offlineReport.id, sharedReport.id])
        XCTAssertEqual(GoalReportsScreen.mergeGoals([remote], [local]), merged)
        XCTAssertEqual(GoalReportsScreen.mergeGoals(merged, [remote]), merged)
    }

    @MainActor
    func testAppTaskStylesApplyWithTheWebPagesStylePolicy() throws {
        let received = expectation(description: "WebKit applied the task stylesheet")
        let observer = AppearanceObserver(received)
        let configuration = WKWebViewConfiguration()
        let controller = configuration.userContentController
        let source = try XCTUnwrap(MainSidebarAppearance.script(host: "example.invalid"))
        controller.add(observer, contentWorld: .defaultClient, name: "appearanceResult")
        controller.addUserScript(WKUserScript(source: source + """

        window.webkit.messageHandlers.appearanceResult.postMessage([
            getComputedStyle(document.querySelector(".nav-item")).borderRadius,
            getComputedStyle(document.querySelector("#tv-search")).borderRadius,
            document.querySelector(".nav-item").dataset.nav
        ]);
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))

        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 768, height: 1024), configuration: configuration)
        let address = try XCTUnwrap(URL(string: "https://example.invalid/static/lifecore-main30.html"))
        page.loadHTMLString("""
        <!DOCTYPE html><html><head>
          <meta http-equiv="Content-Security-Policy" content="default-src 'self'; style-src 'self'">
        </head><body>
          <aside class="sidebar"><button class="nav-item" data-nav="tasks">タスク</button></aside>
          <div data-view="tasks"><label class="tv-search"><input id="tv-search"></label></div>
        </body></html>
        """, baseURL: address)
        wait(for: [received], timeout: 30)
        XCTAssertEqual(observer.values, ["10px", "10px", "tasks"])
        withExtendedLifetime(page) {}
    }

    func testTaskPlacementUsesJapaneseDatesAndChecksMinutePrecision() throws {
        let first = try XCTUnwrap(JapanTime.day("2026-11-17"))
        let start = first.addingTimeInterval(23.5 * 3600)
        let end = first.addingTimeInterval(24.25 * 3600)
        let update = try TaskPlanning.ScheduleUpdate(revision: 4, start: start, end: end)
        XCTAssertEqual(update.day, "2026-11-17")
        XCTAssertEqual(update.clock, "23:30")
        XCTAssertEqual(update.endDay, "2026-11-18")
        XCTAssertEqual(update.endClock, "00:15")
        XCTAssertThrowsError(try TaskPlanning.ScheduleUpdate(revision: 4, start: start,
                                                              end: start.addingTimeInterval(1)))
    }

    func testCalendarPositionsTodayNearNowAndOtherDaysNearTheFirstEvent() throws {
        let today = try XCTUnwrap(JapanTime.day("2026-12-15"))
        let anotherDay = try XCTUnwrap(JapanTime.day("2026-12-16"))
        let afternoon = today.addingTimeInterval(16 * 3600 + 30 * 60)
        XCTAssertEqual(DayTimelineLayout.initialHour(on: today, firstEventMinute: 8 * 60, now: afternoon), 15)
        XCTAssertEqual(DayTimelineLayout.initialHour(on: today, firstEventMinute: nil, now: today), 0)
        XCTAssertEqual(DayTimelineLayout.initialHour(on: anotherDay, firstEventMinute: 14 * 60, now: afternoon), 13)
        XCTAssertEqual(DayTimelineLayout.initialHour(on: anotherDay, firstEventMinute: nil, now: afternoon), 8)
    }

    func testTimelineClipsMidnightAndSeparatesOverlappingEvents() throws {
        let day = try XCTUnwrap(JapanTime.day("2026-11-17"))
        let interval = try XCTUnwrap(JapanTime.calendar.dateInterval(of: .day, for: day))
        func event(_ id: String, _ start: TimeInterval, _ end: TimeInterval) -> ScheduleItem {
            ScheduleItem(id: id, title: id, start: day.addingTimeInterval(start * 60),
                         end: day.addingTimeInterval(end * 60), allDay: false)
        }
        let events = DayTimelineLayout.events([event("first", -30, 90), event("overlap", 60, 120),
                                               event("later", 150, 180), event("tomorrow", 1440, 1500)],
                                              interval: interval)
        XCTAssertEqual(events.map(\.id), ["first", "overlap", "later"])
        XCTAssertEqual(events.map(\.column), [0, 1, 0])
        XCTAssertEqual(events.map(\.columns), [2, 2, 1])
        XCTAssertEqual(events.first?.start, 0)
    }

    func testCalendarAndBoardUseTheirExistingScreens() {
        XCTAssertEqual(LIFECOREPanel.calendar.url.fragment, "calendar")
        XCTAssertEqual(LIFECOREPanel.board.url.fragment, "tasks")
        XCTAssertEqual(LIFECOREPanel.calendar.section, .calendar)
        XCTAssertEqual(LIFECOREPanel.board.section, .tasks)
        XCTAssertTrue(LIFECOREService.main.allows(LIFECOREPanel.calendar.url))
        XCTAssertTrue(LIFECOREService.main.allows(LIFECOREPanel.board.url))
    }

    func testTaskStateFiltersAreSentBeforePagination() throws {
        let states: [(TaskListScope?, String)] = [(.open, "not_completed"), (.completed, "completed"), (nil, "")]
        for (scope, expectedState) in states {
            let query = try ServerTasks.pageQuery(offset: 50, search: "編集", details: false, state: scope,
                                                category: "仕事", project: "id:project-42")
            let window = try XCTUnwrap(query.first { $0.name == "window" }?.value)
            let data = try XCTUnwrap(window.data(using: .utf8))
            let filter = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(filter["state"] as? String, expectedState)
            XCTAssertEqual(filter["offset"] as? Int, 50)
            XCTAssertEqual(filter["search"] as? String, "編集")
            XCTAssertEqual(filter["category"] as? String, "仕事")
            XCTAssertEqual(filter["project"] as? String, "id:project-42")
        }
        XCTAssertTrue(TaskListScope.open.includes(completed: false))
        XCTAssertFalse(TaskListScope.open.includes(completed: true))
        XCTAssertTrue(TaskListScope.completed.includes(completed: true))
    }

    func testTaskCreationKeepsSelectedCategoryAndProjectAfterSavingLocally() throws {
        var task = TaskItem(title: "確認")
        task.category = "仕事"
        task.project = "動画制作"
        task.projectID = "project-42"
        let restored = try JSONDecoder().decode(TaskItem.self, from: JSONEncoder().encode(task))
        let data = try JSONEncoder().encode(ServerTasks.Draft(restored))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(payload["category"] as? String, "仕事")
        XCTAssertEqual(payload["project"] as? String, "動画制作")
        XCTAssertEqual(payload["project_id"] as? String, "project-42")
    }

    func testScheduleSuggestionsSkipPastTimesAndOverlappingEvents() throws {
        let day = try XCTUnwrap(JapanTime.day("2026-11-18"))
        let occupied = ScheduleItem(id: "busy", title: "作業", start: day.addingTimeInterval(9 * 3600),
                                    end: day.addingTimeInterval(10 * 3600), allDay: false)
        let now = day.addingTimeInterval(8 * 3600 + 35 * 60)
        let slots = SchedulePlacement.availableTimes(on: day, duration: 30 * 60, items: [occupied], now: now)
        XCTAssertEqual(slots.first, occupied.end)
        XCTAssertEqual(slots.count, 6)
        XCTAssertTrue(slots.allSatisfy { $0 >= occupied.end })
    }

    func testServiceEntryURLsFollowTheirExistingOrigins() throws {
        for service in LIFECOREService.allCases {
            XCTAssertEqual(LIFECOREService.matching(service.home), service)
            XCTAssertTrue(service.allows(service.home))
        }
        let untrusted = try XCTUnwrap(URL(string: "https://example.com/helth/"))
        XCTAssertNil(LIFECOREService.matching(untrusted))
        XCTAssertFalse(LIFECOREService.helth.allows(untrusted))
        XCTAssertFalse(LIFECOREService.business.allows(LIFECOREService.study.home))
        XCTAssertFalse(LIFECOREService.helth.allows(LIFECOREService.main.home))
    }

    func testNotificationAndWidgetDeepLinks() throws {
        let id = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
        XCTAssertEqual(AppRoute(url: AppRoute.task(id).url), .task(id))
        XCTAssertEqual(AppRoute(url: AppRoute.today.url), .today)
        XCTAssertEqual(AppRoute(url: AppRoute.addEvent.url), .addEvent)
        XCTAssertEqual(AppRoute(url: AppRoute.addTask.url), .addTask)
        let event = AppRoute.calendarEvent(id: "google:fixture@example.test:event?+&", day: "2026-12-15")
        XCTAssertEqual(AppRoute(url: event.url), event)
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "lifecore://calendar-event?id=a&day=2026-12-32"))))
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "lifecore://calendar-event?id=a&id=b"))))
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "lifecore://task/bad-id"))))
        XCTAssertNil(AppRoute(url: try XCTUnwrap(URL(string: "lifecore://today?next=task"))))
    }

    func testRemindersKeepOnlyValidFutureEvents() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let start = now.addingTimeInterval(60)
        let due = now.addingTimeInterval(300)
        var task = TaskItem(title: "資料の提出", due: due, scheduled: start, important: true)
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.start, .due])
        XCTAssertEqual(task.reminders(after: start).map(\.kind), [.due])
        task.due = start
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.start])
        task.phase = .started
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.due])
        task.phase = .completed
        XCTAssertTrue(task.reminders(after: now).isEmpty)
        task.phase = .open
        task.important = false
        XCTAssertTrue(task.reminders(after: now).isEmpty)
    }

    func testWatchNextEventUpdatesAtStartMidnightAndExpiry() throws {
        let firstDay = try XCTUnwrap(JapanTime.day("2026-11-16"))
        let midnight = firstDay.addingTimeInterval(86400)
        let expiry = midnight.addingTimeInterval(86400)
        let morning = firstDay.addingTimeInterval(9 * 3600)
        let tomorrow = midnight.addingTimeInterval(10 * 3600)
        let events = [
            ScheduleItem(id: "all-day", title: "終日", start: firstDay, end: midnight, allDay: true),
            ScheduleItem(id: "today", title: "今日", start: morning, end: morning.addingTimeInterval(3600), allDay: false),
            ScheduleItem(id: "tomorrow", title: "明日", start: tomorrow, end: tomorrow.addingTimeInterval(3600), allDay: false)
        ]
        let snapshot = WatchSnapshot(schedule: events, calendarFetchedAt: firstDay, tasks: [], syncedAt: firstDay)
        let decoded = try JSONDecoder().decode(WatchSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded.today(on: firstDay).map(\.id), ["all-day", "today"])
        XCTAssertEqual(decoded.nextEvent(on: firstDay)?.id, "today")
        XCTAssertNil(decoded.nextEvent(on: morning))
        XCTAssertEqual(decoded.nextEvent(on: midnight)?.id, "tomorrow")
        XCTAssertFalse(decoded.hasCalendar(on: expiry))
        XCTAssertEqual(decoded.widgetDates(from: firstDay), [firstDay, morning, midnight, tomorrow, expiry])
        XCTAssertEqual(decoded.widgetDates(from: expiry), [expiry])
    }

    func testExistingTaskAndSnoozedReminder() throws {
        let legacy = Data(#"{"id":"00000000-0000-4000-8000-000000000001","title":"資料の提出","criteria":"","important":true,"phase":"open"}"#.utf8)
        var task = try JSONDecoder().decode(TaskItem.self, from: legacy)
        XCTAssertNil(task.focusUntil)
        XCTAssertNil(task.attachmentID)
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        task.snoozedUntil = now.addingTimeInterval(600)
        task.due = task.snoozedUntil
        XCTAssertEqual(task.reminders(after: now).map(\.kind), [.snooze])
        task.phase = .completed
        XCTAssertTrue(task.reminders(after: now).isEmpty)
    }

    func testCalendarCanConnectWithoutAToken() throws {
        let now = try XCTUnwrap(JapanTime.day("2026-11-16"))
        let request = try CalendarConnection.makeRequest(token: nil, now: now)
        XCTAssertEqual(request.url?.path, "/api/calendar/events")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let authenticated = try CalendarConnection.makeRequest(token: "test-only", now: now)
        XCTAssertEqual(authenticated.value(forHTTPHeaderField: "Authorization"), "Bearer test-only")
    }

    func testCalendarDistinguishesGoogleReconnectFromTokenErrors() throws {
        let google = Data(#"{"detail":"Googleの認証またはアクセス権を確認して再接続してください"}"#.utf8)
        XCTAssertThrowsError(try CalendarConnection.decodeResponse(google, status: 401)) { error in
            guard let failure = error as? CalendarConnection.Failure, case .googleReconnect = failure else {
                return XCTFail("Expected Google reconnection, got \(error)")
            }
        }
        let denied = Data(#"{"detail":"認証が必要です"}"#.utf8)
        XCTAssertThrowsError(try CalendarConnection.decodeResponse(denied, status: 401)) { error in
            guard let failure = error as? CalendarConnection.Failure, case .unauthorized = failure else {
                return XCTFail("Expected LIFECORE authorization, got \(error)")
            }
        }
    }

    func testTodayPreservesAllDayAndOvernightEventsInJapanTime() throws {
        let value = """
        { "items": [
          { "id": "past", "summary": "前日",
            "start": {"date":"2026-11-15"}, "end": {"date":"2026-11-16"} },
          { "id": "all", "summary": "終日",
            "start": {"date":"2026-11-16"}, "end": {"date":"2026-11-17"} },
          { "id": "night", "summary": "日付をまたぐ",
            "start": {"dateTime":"2026-11-15T23:00:00+09:00"}, "end": {"dateTime":"2026-11-16T02:00:00+09:00"} },
          { "id": "tomorrow", "summary": "翌日",
            "start": {"dateTime":"2026-11-17T00:00:00+09:00"}, "end": {"dateTime":"2026-11-17T00:30:00+09:00"} }
        ] }
        """
        let midnight = try XCTUnwrap(JapanTime.day("2026-11-16"))
        let items = try CalendarConnection.decode(Data(value.utf8))
        let today = ScheduleItem.today(items, on: midnight)
        XCTAssertEqual(today.map(\.id), ["all", "night"])
        XCTAssertEqual(today.first?.timeLabel, "終日")
        XCTAssertEqual(ScheduleItem.today(items, on: midnight.addingTimeInterval(86400)).map(\.id), ["tomorrow"])
    }

    func testRecurringGoogleEventsKeepTheirCalendarForSharedColors() throws {
        let json = """
        {"calendar_id":"primary", "items":[
          {"id":"occurrence", "recurring_event_id":"series",
           "start":{"date":"2026-12-03"}, "end":{"date":"2026-12-04"}}
        ]}
        """
        let event = try XCTUnwrap(CalendarConnection.decode(Data(json.utf8)).first)
        XCTAssertNil(event.googleCalendar)
        XCTAssertEqual(event.googleColorCalendar, "primary")
        XCTAssertEqual(event.id, "occurrence")
    }

    func testQuickTaskPlanningDatesUseJapanDaysWithoutChangingTheDeadline() throws {
        let reference = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-30T16:30:00Z"))
        for (offset, expected) in [(0, "2026-12-31"), (1, "2027-01-01"), (4, "2027-01-04")] {
            var task = TaskItem(title: "予定するタスク")
            task.todayDay = TaskPlanning.plannedDay(after: offset, relativeTo: reference)
            let encoded = try JSONEncoder().encode(ServerTasks.Draft(task))
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(payload["today_day"] as? String, expected)
            XCTAssertNil(payload["due_day"])
            XCTAssertNil(payload["due_clock"])
        }
    }

    func testCalendarDragScrollsAtBothEdgesAndRejectsDistantDrops() throws {
        let viewport = CGRect(x: 100, y: 120, width: 300, height: 500)
        let above = CGPoint(x: 180, y: 100)
        let below = CGPoint(x: 180, y: 635)
        let center = CGPoint(x: 180, y: 400)
        let sidebar = CGPoint(x: 50, y: 120)
        XCTAssertLessThan(CalendarDragEdge.scrollSpeed(at: above, in: viewport), 0)
        XCTAssertGreaterThan(CalendarDragEdge.scrollSpeed(at: below, in: viewport), 0)
        XCTAssertEqual(CalendarDragEdge.scrollSpeed(at: center, in: viewport), 0)
        XCTAssertEqual(CalendarDragEdge.scrollSpeed(at: sidebar, in: viewport), 0)
        XCTAssertEqual(CalendarDragEdge.dropPoint(at: above, in: viewport)?.y, viewport.minY)
        let bottom = try XCTUnwrap(CalendarDragEdge.dropPoint(at: below, in: viewport))
        XCTAssertTrue(viewport.contains(bottom))
        XCTAssertNil(CalendarDragEdge.dropPoint(at: CGPoint(x: 180, y: 720), in: viewport))
        XCTAssertNil(CalendarDragEdge.dropPoint(at: sidebar, in: viewport))
    }
}

@MainActor
private final class AppearanceObserver: NSObject, WKScriptMessageHandler {
    let expectation: XCTestExpectation
    private(set) var values: [String]?

    init(_ expectation: XCTestExpectation) {
        self.expectation = expectation
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        values = message.body as? [String]
        expectation.fulfill()
    }
}
