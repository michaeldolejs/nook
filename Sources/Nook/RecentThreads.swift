import Foundation
import SQLite3

/// The most recent threads of every agent, read from the apps' own records:
/// Claude keeps one file per Code session, Codex and Antigravity a database of threads.
/// Read in the background, newest files first, so it stays cheap.
enum RecentThreads {
    /// Per app; matches the longest list the settings allow.
    static let limit = 20

    static func load() -> [AgentSession] {
        // Each app keeps its own share of the list.
        Array(claude().sorted { $0.updated > $1.updated }.prefix(limit))
            + Array(codex().sorted { $0.updated > $1.updated }.prefix(limit))
            + Array(antigravity().sorted { $0.updated > $1.updated }.prefix(limit))
    }

    private static func claude() -> [AgentSession] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        var files: [(URL, Date)] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        while let url = enumerator?.nextObject() as? URL {
            guard url.lastPathComponent.hasPrefix("local_"), url.pathExtension == "json",
                  let date = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate else { continue }
            files.append((url, date))
        }
        // A session's file changes whenever it is used, so the newest files hold
        // the newest sessions; a few extra make up for archived ones. Files
        // that did not change since the last look are not read again.
        let newest = files.sorted { $0.1 > $1.1 }.prefix(limit + 6)
        lock.lock(); defer { lock.unlock() }
        var next: [URL: (Date, AgentSession?)] = [:]
        let threads = newest.compactMap { url, date -> AgentSession? in
            let thread = cache[url].flatMap { $0.0 == date ? $0.1 : nil } ?? read(url, modified: date)
            next[url] = (date, thread)
            return thread
        }
        cache = next
        return threads
    }

    private static var cache: [URL: (Date, AgentSession?)] = [:]
    private static let lock = NSLock()

    private static func read(_ url: URL, modified date: Date) -> AgentSession? {
        guard let data = try? Data(contentsOf: url),
              let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              record["isArchived"] as? Bool != true,
              let cli = record["cliSessionId"] as? String, !cli.isEmpty else { return nil }
        let activity = (record["lastActivityAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? date
        // The app opens a turn when it starts working and marks its edge when
        // the turn ends: an open turn is a busy session. One quiet for long
        // was cut off (the app closed), not busy.
        let opened = record["turnOpenAt"] as? Double ?? 0
        let edge = record["lastTurnEdgeAt"] as? Double ?? 0
        let busy = opened > edge && Date().timeIntervalSince(activity) < 15 * 60
        let cwd = record["cwd"] as? String ?? ""
        return AgentSession(source: "claude", session: cli,
                            folder: cwd.isEmpty ? "" : URL(fileURLWithPath: cwd).lastPathComponent,
                            title: record["title"] as? String ?? "", state: busy ? .working : .done, updated: activity)
    }

    /// Codex keeps its threads in a database; Nook reads it read-only. A
    /// thread works while its log's last turn has started and not yet ended.
    private static func codex() -> [AgentSession] {
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/state_5.sqlite").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        let sql = """
            SELECT id, COALESCE(NULLIF(name, ''), title), cwd, updated_at_ms, rollout_path FROM threads
            WHERE archived = 0 AND thread_source = 'user' ORDER BY recency_at_ms DESC LIMIT \(limit)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        var threads: [AgentSession] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let updated = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 3)) / 1000)
            let cwd = text(2)
            let busy = Date().timeIntervalSince(updated) < 15 * 60 && turnOpen(log: text(4))
            threads.append(AgentSession(source: "codex", session: text(0),
                                        folder: cwd.isEmpty ? "" : URL(fileURLWithPath: cwd).lastPathComponent,
                                        title: text(1), state: busy ? .working : .done, updated: updated))
        }
        return threads
    }

    /// Antigravity and its IDE each keep a database of conversations, which also
    /// says whether the agent is still busy.
    private static func antigravity() -> [AgentSession] {
        ["antigravity", "antigravity-ide"].flatMap { folder -> [AgentSession] in
            let file = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".gemini/\(folder)/conversation_summaries.db")
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            // While the app is closed its write-ahead files may be missing, and
            // then only a file declared unchanging opens read-only.
            let closed = !FileManager.default.fileExists(atPath: file.path + "-shm")
            return conversations(in: file.absoluteString + (closed ? "?immutable=1" : ""))
        }
    }

    private static func conversations(in uri: String) -> [AgentSession] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        // Conversations with a parent are the agent's own helpers.
        let sql = """
            SELECT conversation_id, COALESCE(NULLIF(title, ''), preview), workspace_uris,
                   CAST(strftime('%s', last_modified_time) AS INTEGER), not_fully_idle AND NOT killed
            FROM conversation_summaries WHERE parent_conversation_id = ''
            ORDER BY last_modified_time DESC LIMIT \(limit)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        var threads: [AgentSession] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let updated = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 3)))
            let busy = sqlite3_column_int(statement, 4) != 0 && Date().timeIntervalSince(updated) < 15 * 60
            // One or more file:// addresses, as a JSON list or separated by commas.
            let workspace = text(2).split(whereSeparator: { "[]\", \n".contains($0) }).first.map(String.init) ?? ""
            threads.append(AgentSession(source: "antigravity", session: text(0),
                                        folder: URL(string: workspace)?.lastPathComponent ?? "",
                                        title: text(1).split(whereSeparator: \.isNewline).first.map(String.init) ?? "",
                                        state: busy ? .working : .done, updated: updated))
        }
        return threads
    }

    /// Whether the last turn in a Codex log started and has not finished.
    private static func turnOpen(log path: String) -> Bool {
        guard !path.isEmpty, let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        let tail = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        let started = tail.range(of: "\"type\":\"task_started\"", options: .backwards)?.lowerBound
        let ended = [tail.range(of: "\"type\":\"task_complete\"", options: .backwards)?.lowerBound,
                     tail.range(of: "\"type\":\"turn_aborted\"", options: .backwards)?.lowerBound].compactMap { $0 }.max()
        guard let started else { return false }
        return ended.map { started > $0 } ?? true
    }
}
