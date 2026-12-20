import Darwin
import Foundation
import SQLite3

struct AntigravityTaskReader {
    private static let maxMaterializedItemsPerColumn = 6
    private static let queryDeadlineSeconds: Double = 2.0
    private static let maxRowsPerDatabase = 200

    private final class QueryDeadline {
        let end: UInt64
        init(seconds: Double) {
            end = DispatchTime.now().uptimeNanoseconds + UInt64(max(seconds, 0.1) * 1_000_000_000)
        }
        var expired: Bool { DispatchTime.now().uptimeNanoseconds >= end }
    }

    private struct RawConversation {
        let id: String
        let title: String
        let workspacePath: String
        let status: String
        let notFullyIdle: Bool
        let killed: Bool
        let archived: Bool
        let updatedAt: Date
    }

    func loadTaskBoard(context: RuntimeLoadContext) -> TaskBoard? {
        let roots = AntigravitySourceRoots.existingRoots(home: context.homeDirectory)
        guard !roots.isEmpty else { return nil }

        var byID: [String: RawConversation] = [:]
        var foundValidDB = false

        for root in roots {
            let dbURL = root.appendingPathComponent("conversation_summaries.db")
            var st = stat()
            guard lstat(dbURL.path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFREG else { continue }

            var db: OpaquePointer?
            let openRC = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
            guard openRC == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 100)

            let deadline = QueryDeadline(seconds: Self.queryDeadlineSeconds)
            sqlite3_progress_handler(db, 1000, { ptr in
                guard let ptr else { return 1 }
                return Unmanaged<QueryDeadline>.fromOpaque(ptr).takeUnretainedValue().expired ? 1 : 0
            }, Unmanaged.passUnretained(deadline).toOpaque())
            defer { sqlite3_progress_handler(db, 0, nil, nil) }

            let archivedIDs = readArchivedIDs(db: db, deadline: deadline)
            let sql = """
            SELECT conversation_id, title, workspace_uris, status,
                   not_fully_idle, killed, last_modified_time
            FROM conversation_summaries
            WHERE COALESCE(parent_conversation_id, '') = ''
            ORDER BY (CASE WHEN status = 'CASCADE_RUN_STATUS_RUNNING' OR not_fully_idle != 0 THEN 1 ELSE 0 END) DESC,
                     last_modified_time DESC
            LIMIT \(Self.maxRowsPerDatabase)
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }
            foundValidDB = true

            while !deadline.expired {
                let rc = sqlite3_step(stmt)
                if rc != SQLITE_ROW { break }
                guard let id = columnText(stmt, 0), !id.isEmpty,
                      let timeRaw = columnText(stmt, 6),
                      let updatedAt = AntigravityDateParser.parse(timeRaw) else { continue }
                let rawTitle = (columnText(stmt, 1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let title = rawTitle.isEmpty
                    ? "Untitled conversation"
                    : HomeSnapshotStore.clipText(rawTitle, bytes: 120)
                let wsPath = AntigravitySourceRoots.primaryWorkspacePath(from: columnText(stmt, 2))
                let status = columnText(stmt, 3) ?? ""
                let notFullyIdle = sqlite3_column_int64(stmt, 4) != 0
                let killed = sqlite3_column_int64(stmt, 5) != 0
                let archived = archivedIDs.contains(id)

                let row = RawConversation(
                    id: id,
                    title: title,
                    workspacePath: wsPath,
                    status: status,
                    notFullyIdle: notFullyIdle,
                    killed: killed,
                    archived: archived,
                    updatedAt: updatedAt
                )
                if let existing = byID[id], existing.updatedAt >= row.updatedAt {
                    continue
                }
                byID[id] = row
            }
        }

        guard foundValidDB else { return nil }

        let dayStart = context.statistics.startOfDay(for: context.now)
        let recentCutoff = context.now.addingTimeInterval(-24 * 3_600)
        var runningCount = 0
        var pendingCount = 0
        var archivedCount = 0
        var runningItems: [TaskItem] = []
        var pendingItems: [TaskItem] = []
        var archivedItems: [TaskItem] = []

        for conv in byID.values.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let cls = TaskSourceClassifier.antigravityConversation(
                status: conv.status,
                notFullyIdle: conv.notFullyIdle,
                killed: conv.killed,
                archived: conv.archived
            )
            switch cls.columnKind {
            case .active:
                runningCount += 1
                if runningItems.count < Self.maxMaterializedItemsPerColumn {
                    runningItems.append(makeItem(conv, classification: cls))
                }
            case .done:
                guard conv.updatedAt >= dayStart else { continue }
                archivedCount += 1
                if archivedItems.count < Self.maxMaterializedItemsPerColumn {
                    archivedItems.append(makeItem(conv, classification: cls))
                }
            case .pending:
                guard !conv.killed, conv.updatedAt >= recentCutoff else { continue }
                pendingCount += 1
                if pendingItems.count < Self.maxMaterializedItemsPerColumn {
                    pendingItems.append(makeItem(conv, classification: cls))
                }
            case .scheduled:
                continue
            }
        }

        return TaskBoard(
            refreshedAt: context.now,
            columns: [
                TaskColumn(id: .active, title: "运行中", count: runningCount, items: runningItems),
                TaskColumn(id: .pending, title: "待继续", count: pendingCount, items: pendingItems),
                TaskColumn(id: .scheduled, title: "定时", count: 0, items: []),
                TaskColumn(id: .done, title: "今日归档", count: archivedCount, items: archivedItems)
            ]
        )
    }

    private func makeItem(
        _ conv: RawConversation,
        classification: TaskClassification
    ) -> TaskItem {
        let workspaceName = conv.workspacePath.isEmpty
            ? "Antigravity"
            : URL(fileURLWithPath: conv.workspacePath).lastPathComponent
        let chipText: String
        switch classification.displayState {
        case .running:  chipText = "运行中"
        case .archived: chipText = "今日归档"
        case .unknown:  chipText = "状态未知"
        default:        chipText = "待继续"
        }
        return TaskItem(
            id: "antigravity:\(conv.id)",
            code: String(conv.id.prefix(8)),
            title: conv.title,
            detail: workspaceName,
            chip: chipText,
            updatedAt: conv.updatedAt,
            tokens: nil,
            kind: classification.columnKind,
            threadID: nil,
            runtimeState: classification.displayState == .running ? .running : .recorded,
            isRealtime: false,
            sourceKind: .antigravityConversation,
            displayState: classification.displayState,
            stateBasis: classification.displayState == .archived ? .archive : .explicit,
            rawStatus: conv.status
        )
    }

    private func readArchivedIDs(db: OpaquePointer, deadline: QueryDeadline) -> Set<String> {
        var result = Set<String>()
        var stmt: OpaquePointer?
        let sql = "SELECT DISTINCT conversation_id FROM conversations_fts WHERE archived = 1 LIMIT 500"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return result
        }
        defer { sqlite3_finalize(stmt) }
        while !deadline.expired && sqlite3_step(stmt) == SQLITE_ROW {
            if let id = columnText(stmt, 0), !id.isEmpty {
                result.insert(id)
            }
        }
        return result
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: ptr)
    }
}
