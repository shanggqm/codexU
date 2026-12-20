import Foundation

enum TaskRuntimeSelfTest {
    static func run() -> Bool {
        var failures: [String] = []

        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failures.append(message) }
        }

        let now = Date()
        expect(
            TaskActivityClassifier.column(updatedAt: now.addingTimeInterval(-30 * 60), now: now) == .active,
            "recently active task should stay in the active column"
        )
        expect(
            TaskActivityClassifier.column(updatedAt: now.addingTimeInterval(-3 * 60 * 60), now: now) == .pending,
            "older task should move to the pending column"
        )
        expect(
            TaskActivityClassifier.column(updatedAt: nil, now: now) == .pending,
            "task without activity time should remain pending"
        )
        expect(
            TaskSourceClassifier.codexThread(updatedAt: now, now: now).displayState == .recentlyActive,
            "recent Codex activity should be presented as recently active"
        )
        expect(
            TaskSourceClassifier.codexThread(updatedAt: nil, now: now).displayState == .continueLater,
            "Codex task without activity time should be presented as continue later"
        )
        expect(
            TaskSourceClassifier.claudeTask(rawStatus: "running")
                == TaskClassification(columnKind: .active, displayState: .running),
            "Claude running status should stay active"
        )
        expect(
            TaskSourceClassifier.claudeTask(rawStatus: "error")
                == TaskClassification(columnKind: .pending, displayState: .failed),
            "Claude errors should remain in pending with a failed state"
        )
        expect(
            TaskSourceClassifier.claudeTask(rawStatus: "blocked")
                == TaskClassification(columnKind: .pending, displayState: .blocked),
            "Claude blocked status should remain in pending"
        )
        expect(
            TaskSourceClassifier.claudeTask(rawStatus: "new-status")
                == TaskClassification(columnKind: .pending, displayState: .unknown),
            "unknown Claude status should degrade explicitly"
        )

        let utcFormatter = ISO8601DateFormatter()
        let scheduleNow = utcFormatter.date(from: "2026-12-31T23:30:00Z")!
        let dailySchedule = TaskScheduleParser.presentation(
            rrule: "DTSTART;TZID=Asia/Shanghai:20260101T090000\nRRULE:FREQ=DAILY;INTERVAL=1",
            now: scheduleNow
        )
        expect(dailySchedule.summary == "每天 09:00", "daily schedule should include its local time")
        expect(
            dailySchedule.nextRunAt == utcFormatter.date(from: "2027-01-01T01:00:00Z"),
            "daily next run should respect timezone and cross-year boundaries"
        )

        let weeklyNow = utcFormatter.date(from: "2026-07-16T02:00:00Z")!
        let weeklySchedule = TaskScheduleParser.presentation(
            rrule: "DTSTART;TZID=Asia/Shanghai:20260629T090000\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;INTERVAL=1",
            now: weeklyNow
        )
        expect(weeklySchedule.summary == "每周一三五 09:00", "weekly summary should preserve weekdays")
        expect(
            weeklySchedule.nextRunAt == utcFormatter.date(from: "2026-07-17T01:00:00Z"),
            "weekly next run should select the nearest configured weekday"
        )

        let missingTimezone = TaskScheduleParser.presentation(
            rrule: "RRULE:FREQ=WEEKLY;BYHOUR=11;BYMINUTE=0;BYDAY=MO,WE,FR",
            now: weeklyNow
        )
        expect(missingTimezone.summary == "每周一三五 11:00", "verifiable cadence should survive missing timezone")
        expect(missingTimezone.nextRunAt == nil, "missing timezone must not produce a guessed next run")

        let unsupported = TaskScheduleParser.presentation(
            rrule: "DTSTART;TZID=Asia/Shanghai:20260716T090000\nRRULE:FREQ=MINUTELY;INTERVAL=30",
            now: weeklyNow
        )
        expect(unsupported.summary == "每 30 分钟", "unsupported recurrence should still have a cadence summary")
        expect(unsupported.nextRunAt == nil, "unsupported recurrence must not produce a next run")
        expect(
            TaskThreadVisibility.isSubagent(["threadSource": "subagent"]),
            "direct subagent source should be filtered"
        )
        expect(
            TaskThreadVisibility.isSubagent(["source": ["subAgent": ["depth": 1]]]),
            "structured subagent source should be filtered"
        )
        expect(
            !TaskThreadVisibility.isSubagent(["threadSource": "user"]),
            "user thread should remain visible"
        )

        var reducer = TaskRuntimeReducer()
        reducer.replaceThreads([
            [
                "id": "active-with-unknown-flag",
                "updatedAt": Int(now.timeIntervalSince1970),
                "status": ["type": "active", "activeFlags": ["unknownFlag"]]
            ],
            [
                "id": "input-thread",
                "updatedAt": Int(now.timeIntervalSince1970),
                "status": ["type": "active", "activeFlags": ["waitingOnUserInput"]]
            ],
            [
                "id": "running-thread",
                "updatedAt": Int(now.timeIntervalSince1970),
                "status": ["type": "active", "activeFlags": []]
            ],
            [
                "id": "record-thread",
                "updatedAt": Int(now.timeIntervalSince1970),
                "status": ["type": "notLoaded"]
            ],
            [
                "id": "hidden-subagent",
                "threadSource": "subagent",
                "updatedAt": Int(now.timeIntervalSince1970),
                "status": ["type": "active", "activeFlags": []]
            ]
        ], connectionMode: .isolated)

        var snapshot = reducer.snapshot(at: now)
        expect(
            snapshot.records["active-with-unknown-flag"]?.state == .running,
            "unknown flags should not create a distinct task state"
        )
        expect(snapshot.records["input-thread"]?.state == .waitingInput, "input flag should map to waitingInput")
        expect(snapshot.records["running-thread"]?.state == .running, "active without flags should map to running")
        expect(snapshot.records["record-thread"]?.state == .recorded, "notLoaded should remain recorded")
        expect(snapshot.records["record-thread"]?.isRealtime == false, "notLoaded should not be presented as realtime")
        expect(snapshot.records["hidden-subagent"] == nil, "subagent should not enter the live task snapshot")

        let recentItem = TaskItem(
            id: "record-thread-active",
            code: "COD-TEST",
            title: "Recent task",
            detail: "",
            chip: "Active",
            updatedAt: now,
            tokens: nil,
            kind: .active,
            threadID: "record-thread",
            sourceKind: .codexThread,
            displayState: .recentlyActive,
            stateBasis: .activityWindow
        )
        let baseBoard = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "Active", count: 1, items: [recentItem]),
            TaskColumn(id: .pending, title: "Pending", count: 0, items: []),
            TaskColumn(id: .scheduled, title: "Scheduled", count: 0, items: []),
            TaskColumn(id: .done, title: "Done", count: 0, items: [])
        ])
        let recordedSnapshot = CodexTaskLiveSnapshot(
            connectionMode: .isolated,
            records: [
                "record-thread": TaskLiveRecord(
                    threadID: "record-thread",
                    name: nil,
                    state: .recorded,
                    updatedAt: now,
                    turnID: nil,
                    connectionMode: .isolated
                )
            ],
            refreshedAt: now
        )
        let mergedBoard = baseBoard.merging(recordedSnapshot, now: now)
        expect(
            mergedBoard.columns.first(where: { $0.id == .active })?.items.contains(where: { $0.threadID == "record-thread" }) == true,
            "notLoaded snapshot must not move a recently active task to pending"
        )

        reducer.disconnect()
        snapshot = reducer.snapshot(at: now)
        expect(snapshot.connectionMode == .disconnected, "disconnect should publish disconnected mode")
        expect(snapshot.records["running-thread"]?.state == .disconnected, "active task should become disconnected")
        expect(snapshot.records["input-thread"]?.state == .disconnected, "input task should become disconnected")

        let attention = TaskAttentionSelector.highestPriority([
            TaskAttentionItem(id: "update", kind: .update, runtimeScope: nil, threadID: nil, title: "Update", since: nil),
            TaskAttentionItem(id: "drift", kind: .inferenceDegradation, runtimeScope: .codex, threadID: nil, comboID: "gpt-5.4::xhigh", title: "5.4 XHigh · 54", since: nil),
            TaskAttentionItem(id: "failure", kind: .failure, runtimeScope: .codex, threadID: "a", title: "Failure", since: now),
            TaskAttentionItem(id: "input", kind: .userInput, runtimeScope: .codex, threadID: "b", title: "Input", since: now.addingTimeInterval(-10))
        ])
        expect(attention?.id == "input", "user input must outrank failure, drift, and update")
        let driftVsData = TaskAttentionSelector.highestPriority([
            TaskAttentionItem(id: "data", kind: .dataIssue, runtimeScope: .codex, threadID: nil, title: "Codex", since: now),
            TaskAttentionItem(id: "drift", kind: .inferenceDegradation, runtimeScope: .codex, threadID: nil, comboID: "gpt-5.4::xhigh", title: "5.4 XHigh · 54", since: nil)
        ])
        expect(driftVsData?.id == "drift", "high-risk inference degradation must outrank dataIssue and update")

        let waitingItem = TaskItem(
            id: "waiting-thread",
            code: "COD-WAIT",
            title: "Waiting task",
            detail: "",
            chip: "recentlyActive",
            updatedAt: now,
            tokens: nil,
            kind: .active,
            threadID: "waiting-thread",
            runtimeState: .waitingInput,
            isRealtime: true,
            sourceKind: .codexThread,
            displayState: .recentlyActive,
            stateBasis: .activityWindow
        )
        let waitingBoard = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "Recent", count: 1, items: [waitingItem])
        ])
        expect(
            waitingBoard.attentionItems(scope: .codex).isEmpty,
            "waiting-input live state must not be exposed as a product attention item"
        )

        // Verify TaskProjectBoardBuilder: 3-column distribution, case-insensitive merging, unassigned fallback, and Scheduled pinned to rightmost column first row.
        func makeProjectTask(
            id: String,
            detail: String,
            kind: TaskColumnKind,
            source: TaskSourceKind,
            updatedAt: Date? = nil,
            nextRunAt: Date? = nil
        ) -> TaskItem {
            TaskItem(
                id: id,
                code: id.uppercased(),
                title: "Task \(id)",
                detail: detail,
                chip: kind.rawValue,
                updatedAt: updatedAt,
                tokens: nil,
                kind: kind,
                threadID: source == .codexThread ? id : nil,
                sourceKind: source,
                displayState: kind == .scheduled ? .scheduled : (kind == .active ? .recentlyActive : (kind == .done ? .archived : .continueLater)),
                stateBasis: kind == .scheduled ? .scheduleConfig : .activityWindow,
                nextRunAt: nextRunAt
            )
        }

        let codexBoard = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "Active", count: 3, items: [
                makeProjectTask(id: "c1", detail: "codexU", kind: .active, source: .codexThread, updatedAt: now),
                makeProjectTask(id: "c2", detail: "alpha", kind: .active, source: .codexThread, updatedAt: now.addingTimeInterval(-60)),
                makeProjectTask(id: "c3", detail: "beta", kind: .active, source: .codexThread, updatedAt: now.addingTimeInterval(-120))
            ]),
            TaskColumn(id: .pending, title: "Pending", count: 2, items: [
                makeProjectTask(id: "c4", detail: "gamma", kind: .pending, source: .codexThread, updatedAt: now.addingTimeInterval(-180)),
                makeProjectTask(id: "c5", detail: "", kind: .pending, source: .codexThread, updatedAt: now.addingTimeInterval(-240))
            ]),
            TaskColumn(id: .scheduled, title: "Scheduled", count: 1, items: [
                makeProjectTask(id: "a1", detail: "每日 09:00", kind: .scheduled, source: .codexAutomation, nextRunAt: now.addingTimeInterval(3600))
            ]),
            TaskColumn(id: .done, title: "Done", count: 0, items: [])
        ])
        let agyBoard = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "Active", count: 1, items: [
                makeProjectTask(id: "g1", detail: "CodexU", kind: .active, source: .antigravityConversation, updatedAt: now.addingTimeInterval(-10))
            ]),
            TaskColumn(id: .pending, title: "Pending", count: 1, items: [
                makeProjectTask(id: "g2", detail: "Antigravity", kind: .pending, source: .antigravityConversation, updatedAt: now.addingTimeInterval(-300))
            ]),
            TaskColumn(id: .scheduled, title: "Scheduled", count: 0, items: []),
            TaskColumn(id: .done, title: "Done", count: 0, items: [])
        ])

        let withSched = TaskProjectBoardBuilder.build(from: [codexBoard, agyBoard])
        expect(withSched.columns.count == 3, "project board must default to 3 columns")
        expect(withSched.projectCount == 4, "codexU/CodexU should merge case-insensitively into 4 distinct projects")
        expect(withSched.columns[0].first?.title == "codexU", "highest active-count project (codexU: 2 active) must be row 0 col 0")
        expect(withSched.columns[0].first?.runtimes.count == 2, "merged codexU group should track both Codex and Antigravity runtimes")
        expect(withSched.columns[1].first?.title == "alpha", "second project (alpha) must be row 0 col 1")
        expect(withSched.columns[2].first?.kind == .scheduled, "scheduled group must always occupy rightmost column first row")
        expect(withSched.columns[0].dropFirst().first?.title == "beta", "third project (beta) must wrap to col 0 row 1")
        expect(withSched.columns[1].dropFirst().first?.title == "gamma", "fourth project (gamma) must flow to col 1 row 1")
        expect(withSched.columns[2].dropFirst().first?.kind == .unassigned, "unassigned group must flow to col 2 row 1 right below scheduled")
        expect(withSched.columns[2].dropFirst().first?.items.count == 2, "empty Codex workspace and Antigravity fallback must group under unassigned")

        // Without scheduled tasks, projects flow strictly col 0 -> col 1 -> col 2 -> col 0.
        let noSchedBoard = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "Active", count: 4, items: [
                makeProjectTask(id: "p1", detail: "one", kind: .active, source: .codexThread, updatedAt: now),
                makeProjectTask(id: "p2", detail: "two", kind: .active, source: .codexThread, updatedAt: now.addingTimeInterval(-10)),
                makeProjectTask(id: "p3", detail: "three", kind: .active, source: .codexThread, updatedAt: now.addingTimeInterval(-20)),
                makeProjectTask(id: "p4", detail: "four", kind: .active, source: .codexThread, updatedAt: now.addingTimeInterval(-30))
            ])
        ])
        let withoutSched = TaskProjectBoardBuilder.build(from: [noSchedBoard])
        expect(withoutSched.columns[0].map(\.title) == ["one", "four"], "without scheduled, col 0 should receive 1st and 4th projects")
        expect(withoutSched.columns[1].map(\.title) == ["two"], "without scheduled, col 1 should receive 2nd project")
        expect(withoutSched.columns[2].map(\.title) == ["three"], "without scheduled, col 2 should receive 3rd project")

        // Single project + scheduled must still keep scheduled in rightmost column (col 2) first row!
        let oneProjPlusSched = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "Active", count: 1, items: [
                makeProjectTask(id: "s1", detail: "solo", kind: .active, source: .codexThread, updatedAt: now)
            ]),
            TaskColumn(id: .scheduled, title: "Scheduled", count: 1, items: [
                makeProjectTask(id: "sa1", detail: "每日 09:00", kind: .scheduled, source: .codexAutomation)
            ])
        ])
        let soloLayout = TaskProjectBoardBuilder.build(from: [oneProjPlusSched])
        expect(soloLayout.columns[0].first?.title == "solo", "solo project should be in col 0")
        expect(soloLayout.columns[1].isEmpty, "col 1 stays empty so scheduled remains in rightmost col 2")
        expect(soloLayout.columns[2].first?.kind == .scheduled, "scheduled must remain in col 2 first row even with 1 project")

        if failures.isEmpty {
            print("task runtime self-test passed")
            return true
        }
        for failure in failures {
            print("task runtime self-test failed: \(failure)")
        }
        return false
    }
}
