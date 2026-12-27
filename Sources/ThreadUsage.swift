import Foundation
import SQLite3
import CryptoKit

struct Tokens: Codable, Equatable {
    let input: Int
    let cached: Int
    let output: Int
    var total: Int { input + output } // Cache reads and reasoning are already included.
    static let zero = Tokens(input: 0, cached: 0, output: 0)
    static func + (a: Self, b: Self) -> Self {
        Self(input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output)
    }
}

struct ThreadReport: Encodable {
    let rows: [ThreadUsage]
    let windows: [WindowUsage]
    let links: [String:URL]
    enum CodingKeys: CodingKey { case rows, windows }
}

struct ThreadUsage: Encodable {
    enum Activity: String, Encodable {
        case running, agentsWorking, waiting, starting, queued
    }

    let title: String
    let model: String
    var threadKey: String? = nil
    let running: Bool
    let activity: Activity?
    let partial: Bool
    let tokens: Tokens?
    let turn: Int?
    let minuteTokens: Tokens?
    let costPerMinute: Double?
    let totalCost: Double?
    let costPartial: Bool
    var perMinute: Int? { minuteTokens?.total }
}

// The projection's tokenUsage is context usage for a single request. Only
// turnTokenUsage is additive. Until a turn settles, count distinct requests
// from the local native usage events, then replace them with T3's final count.
final class ThreadReader {
    fileprivate let directory: URL
    private var rates = ModelRates()
    private var logs = [String: UsageLog]()
    private let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    init(directory: URL) { self.directory = directory }

    private struct Turn {
        let thread, title, model, tier, driver, session, nativeTurn, start, end: String
        let instance: String
        let writes: Int
        let capacity: Int?
        let running, partial: Bool
        let tokens: Tokens?
    }

    private struct ListedThread {
        let id, title, model: String
        let activity: ThreadUsage.Activity?
    }

    private enum Failure: Error { case unavailable }

    private func snapshot(since: String) throws -> ([ListedThread], [Turn]) {
        let file = directory.appendingPathComponent("statev2.sqlite")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK
        else { throw Failure.unavailable }
        sqlite3_busy_timeout(db, 150)
        // Both reads must see the same run and turn state as T3 updates its WAL.
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw Failure.unavailable }
        let listed = try threads(in:db)
        return (listed, try turns(in:db, since:since, visible:listed.map(\.id)))
    }

    private func threads(in db: OpaquePointer?) throws -> [ListedThread] {
        // Delegated work can outlive its parent's run. Attribute its activity
        // to the top-level thread, including when the immediate parent is nested.
        let sql = """
        WITH roots AS MATERIALIZED (
          SELECT thread_id, title, json_extract(payload_json,'$.modelSelection.model') AS model
          FROM orchestration_v2_projection_threads
          WHERE deleted_at IS NULL AND archived_at IS NULL
            AND json_extract(payload_json,'$.lineage.parentThreadId') IS NULL
            AND json_extract(payload_json,'$.lineage.relationshipToParent') IS NOT 'subagent'
            AND json_extract(payload_json,'$.lineage.sideChat') IS NOT 1
            AND json_extract(payload_json,'$.lineage.workflowStep') IS NOT 1
            AND json_type(payload_json,'$.delegatedFrom') IS NOT 'object'
            AND json_extract(payload_json,'$.handoff.state') IS NOT 'departed'
        ), active_runs AS (
          SELECT r.thread_id, max(r.requested_at) AS last_seen,
                 max(CASE r.status WHEN 'running' THEN 4 WHEN 'waiting' THEN 3
                      WHEN 'queued' THEN 1 ELSE 2 END) AS phase
          FROM orchestration_v2_projection_runs r
          JOIN roots t ON t.thread_id=r.thread_id
          WHERE r.status IN ('queued','preparing','starting','running','waiting') AND r.completed_at IS NULL
          GROUP BY r.thread_id
        ), active_agents AS (
          SELECT coalesce(json_extract(t.payload_json,'$.lineage.rootThreadId'),a.thread_id) AS root_id,
                 max(a.started_at) AS last_seen
          FROM orchestration_v2_projection_subagents a
          JOIN orchestration_v2_projection_threads t ON t.thread_id=a.thread_id
          WHERE a.status IN ('pending','queued','preparing','starting','running','waiting') AND a.completed_at IS NULL
            AND t.deleted_at IS NULL AND t.archived_at IS NULL
          GROUP BY root_id
        ), usage AS (
          SELECT v.thread_id, max(v.status='running') AS running,
                 max(coalesce(v.completed_at,v.started_at)) AS last_seen
          FROM orchestration_v2_projection_provider_turns v
          JOIN roots t ON t.thread_id=v.thread_id
          JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id=v.provider_thread_id
          WHERE p.owner_node_id IS NULL
          GROUP BY v.thread_id
        ), candidates AS (
          SELECT t.thread_id,t.title,t.model,
                 CASE WHEN a.root_id IS NOT NULL THEN 'agentsWorking'
                      WHEN r.phase=3 THEN 'waiting'
                      WHEN u.running=1 OR r.phase=4 THEN 'running'
                      WHEN r.phase=2 THEN 'starting'
                      WHEN r.phase=1 THEN 'queued' END AS activity,
                 max(coalesce(u.last_seen,''),coalesce(r.last_seen,''),coalesce(a.last_seen,'')) AS last_seen
          FROM roots t
          LEFT JOIN usage u ON u.thread_id=t.thread_id
          LEFT JOIN active_runs r ON r.thread_id=t.thread_id
          LEFT JOIN active_agents a ON a.root_id=t.thread_id
          WHERE u.thread_id IS NOT NULL OR r.thread_id IS NOT NULL OR a.root_id IS NOT NULL
        ), chosen AS (
          SELECT * FROM candidates WHERE activity IS NOT NULL UNION ALL
          SELECT * FROM (
            SELECT * FROM candidates WHERE activity IS NULL ORDER BY last_seen DESC,thread_id LIMIT 10
          )
        )
        SELECT thread_id,title,model,activity FROM chosen ORDER BY activity IS NULL,last_seen DESC,thread_id
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure.unavailable }
        func field(_ i: Int32) -> String { sqlite3_column_text(stmt,i).map { String(cString:$0) } ?? "" }
        var result = [ListedThread]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                result.append(ListedThread(id:field(0), title:field(1), model:field(2),
                    activity:ThreadUsage.Activity(rawValue:field(3))))
            case SQLITE_DONE: return result
            default: throw Failure.unavailable
            }
        }
    }

    private func turns(in db: OpaquePointer?, since: String, visible: [String]) throws -> [Turn] {
        // Quota attribution still uses all eligible usage in the window.
        let sql = """
        SELECT v.thread_id, t.title,
               coalesce(json_extract(r.payload_json,'$.modelSelection.model'),
                        json_extract(v.payload_json,'$.turnTokenUsage.models[0]'),
                        json_extract(t.payload_json,'$.modelSelection.model'),p.driver),
               p.driver, p.provider_session_id, json_extract(v.payload_json,'$.nativeTurnRef.nativeId'),
               v.started_at, v.completed_at, v.status,
               json_extract(v.payload_json,'$.turnTokenUsage.usageStatus'),
               json_extract(v.payload_json,'$.turnTokenUsage.inputTokens'),
               json_extract(v.payload_json,'$.turnTokenUsage.cachedInputTokens'),
               json_extract(v.payload_json,'$.turnTokenUsage.outputTokens'),
               (SELECT CASE json_extract(opt.value,'$.id')
                         WHEN 'serviceTier' THEN json_extract(opt.value,'$.value')
                         WHEN 'fastMode' THEN CASE WHEN json_extract(opt.value,'$.value')=1 THEN 'fast' END
                       END
                  FROM json_each(r.payload_json,'$.modelSelection.options') opt
                 WHERE opt.type='object' AND json_extract(opt.value,'$.id') IN ('serviceTier','fastMode')
                 LIMIT 1),
               coalesce(r.provider_instance_id, p.provider_instance_id),
               json_extract(v.payload_json,'$.turnTokenUsage.cacheCreationTokens'),
               json_extract(v.payload_json,'$.tokenUsage.maxTokens')
        FROM orchestration_v2_projection_provider_turns v
        JOIN orchestration_v2_projection_threads t ON t.thread_id=v.thread_id
        JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id=v.provider_thread_id
        LEFT JOIN orchestration_v2_projection_run_attempts a ON a.attempt_id=v.run_attempt_id
        LEFT JOIN orchestration_v2_projection_runs r ON r.run_id=a.run_id
        WHERE p.owner_node_id IS NULL AND t.deleted_at IS NULL
          AND (v.thread_id IN (SELECT value FROM json_each(?2)) OR v.completed_at >= ?1 OR v.status='running')
        ORDER BY v.thread_id, (v.status='running') DESC, v.started_at DESC
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure.unavailable }
        let ids = String(decoding:try JSONEncoder().encode(visible),as:UTF8.self)
        let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt,1,since,-1,transient) == SQLITE_OK,
              sqlite3_bind_text(stmt,2,ids,-1,transient) == SQLITE_OK
        else { throw Failure.unavailable }
        func field(_ i: Int32) -> String {
            sqlite3_column_text(stmt,i).map { String(cString: $0) } ?? ""
        }
        func number(_ i: Int32) -> Int { max(0, Int(sqlite3_column_int64(stmt,i))) }
        var rows = [Turn]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                let tokens = sqlite3_column_type(stmt,10) == SQLITE_INTEGER && sqlite3_column_type(stmt,12) == SQLITE_INTEGER
                    ? Tokens(input:number(10), cached:number(11), output:number(12)) : nil
                rows.append(Turn(thread:field(0), title:field(1), model:field(2), tier:field(13), driver:field(3),
                    session:field(4), nativeTurn:field(5), start:field(6), end:field(7),
                    instance:field(14), writes:number(15), capacity:number(16) > 0 ? number(16) : nil,
                    running:field(8) == "running", partial:field(9) != "complete", tokens:tokens))
            case SQLITE_DONE: return rows
            default: throw Failure.unavailable
            }
        }
    }

    func report(now: Date = Date(), windows: [UsageWindow] = [], personal: [CachedTurn] = []) throws -> ThreadReport {
        let since = stamp.string(from: now.addingTimeInterval(-60))
        let until = stamp.string(from: now)
        let (listed, rows) = try snapshot(since:windows.map(\.start).min() ?? until)
        let groups = Dictionary(grouping:rows, by: \.thread)
        let visible = Dictionary(uniqueKeysWithValues:listed.map { ($0.id,$0) })
        rates.update(directory:directory, models:Set(rows.map(\.model) + personal.map(\.model)))
        var shares = windows.map { _ in [String:ThreadShare]() }
        var coverage = windows.map { _ in TurnCoverage() }
        var seen = Set<String>(), watching = Set<String>()
        defer { logs = logs.filter { watching.contains($0.key) } }
        var usage = [String:ThreadUsage]()
        for first in rows {
            guard seen.insert(first.thread).inserted, let turns = groups[first.thread] else { continue }
            var total: Tokens?, latest: Int?, minute: Tokens?, partial = false
            var cost: Double? = 0, totalCost: Double?, costPartial = false
            for (index, turn) in turns.enumerated() {
                let matching = windows.indices.filter { i in
                    let w = windows[i]
                    return turn.start <= w.end && (turn.running || turn.end >= w.start) &&
                        w.matches(instance:turn.instance, driver:turn.driver, model:turn.model)
                }
                // Antigravity has no per-request log here. A turn crossing
                // the window boundary cannot be split from its final total.
                if turn.driver == "antigravity" {
                    for i in matching {
                        let window = windows[i]
                        if turn.running || turn.end > window.end {
                            if turn.start >= window.start { coverage[i].unfinished += 1 }
                        } else if turn.start < window.start || turn.tokens == nil {
                            coverage[i].unavailable += 1
                        } else if turn.partial {
                            coverage[i].partial += 1
                        } else {
                            coverage[i].counted += 1
                        }
                    }
                }
                let rate = rates[turn.model, turn.driver]
                let live = turn.running || turn.end > since
                let crossesBoundary = matching.contains { turn.start < windows[$0].start || turn.end > windows[$0].end }
                // A sum across many requests must never trigger a long-context premium.
                let possibleContext = min(turn.tokens?.input ?? 0, turn.capacity ?? Int.max)
                let needsRequests = rate?.couldUseLongContext(possibleContext) == true
                var events = [UsageLog.Entry]()
                if live || crossesBoundary || needsRequests {
                    if watching.insert(turn.thread).inserted {
                        let log = logs[turn.thread] ?? UsageLog()
                        log.update(directory:directory, thread:turn.thread)
                        logs[turn.thread] = log
                    }
                    events = logs[turn.thread]?.matches(session:turn.session, turn:turn.nativeTurn,
                        driver:turn.driver, start:turn.start, end:turn.end) ?? []
                }
                func price(_ event: UsageLog.Entry) -> Double? {
                    rate?.cost(tokens:event.tokens, writes:event.writes, tier:turn.tier)
                }
                let observed = events.reduce(Tokens.zero) { $0 + $1.tokens }
                let count = turn.running && !events.isEmpty ? observed : turn.tokens
                if live && !events.isEmpty {
                    var recent = Tokens.zero
                    for event in events where event.time > since && event.time <= until {
                        recent = recent + event.tokens
                        if let sum = cost, let charge = price(event) { cost = sum + charge }
                        else { cost = nil }
                    }
                    minute = (minute ?? .zero) + recent
                }
                if index == 0 { latest = count?.total }
                if !turn.running && (turn.partial || count == nil) { partial = true }
                guard let count else { continue }
                total = (total ?? .zero) + count
                let charge: Double?
                if !events.isEmpty && observed == count {
                    charge = events.reduce(Optional(0.0)) { sum, event in
                        guard let sum, let value = price(event) else { return nil }
                        return sum + value
                    }
                } else {
                    // Older logs may have rotated. Use T3's settled counters at
                    // the turn's base tier, including the recorded cache writes.
                    charge = rate?.cost(tokens:count, writes:turn.writes, tier:turn.tier, perRequest:false)
                }
                if let charge { totalCost = (totalCost ?? 0) + charge }
                else if count.total > 0 { costPartial = true }

                for i in matching {
                    let w = windows[i]
                    var share = shares[i][turn.thread] ?? ThreadShare(title:turn.title)
                    if turn.start >= w.start && !turn.running && turn.end <= w.end {
                        share.add(count.total, charge)
                    } else {
                        // Include only requests inside the window and no later
                        // than the provider's last check, even for running turns.
                        for event in events where event.time >= w.start && event.time <= w.end {
                            share.add(event.tokens.total, price(event))
                        }
                    }
                    if share.tokens > 0 { shares[i][turn.thread] = share }
                }
            }
            if let thread = visible[first.thread] {
                usage[first.thread] = ThreadUsage(title:thread.title, model:first.model, running:thread.activity != nil,
                    activity:thread.activity, partial:partial,
                    tokens:total, turn:latest, minuteTokens:minute, costPerMinute:minute == nil ? nil : cost,
                    totalCost:totalCost, costPartial:partial || costPartial)
            }
        }
        let environment = (try? String(contentsOf:directory.appendingPathComponent("environment-id"),
                                       encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        var links = [String:URL]()
        let result = listed.map { thread in
            var row = usage[thread.id] ?? ThreadUsage(title:thread.title, model:thread.model, running:thread.activity != nil,
                activity:thread.activity, partial:false, tokens:nil, turn:nil, minuteTokens:nil,
                costPerMinute:nil, totalCost:nil, costPartial:false)
            if let url = Reviews.threadURL(thread.id,environment:environment) {
                let key = "t:" + thread.id
                row.threadKey = key
                links[key] = url
            }
            return row
        }
        // Only settled remote counters contribute to costs. For snapshots
        // without an end time, count the gap in the window where it started.
        for turn in personal {
            guard let time = turn.completed ?? turn.started else { continue }
            for i in windows.indices {
                let w = windows[i]
                guard w.instance.hasPrefix("personal/"), time >= w.start, time <= w.end,
                      w.matches(instance:turn.instance, driver:turn.driver, model:turn.model) else { continue }
                guard turn.completed != nil else { coverage[i].unfinished += 1; continue }
                guard let input = turn.input, let output = turn.output else {
                    coverage[i].unavailable += 1
                    continue
                }
                if turn.partial { coverage[i].partial += 1 } else { coverage[i].counted += 1 }
                let tokens = Tokens(input:input, cached:turn.cached, output:output)
                guard tokens.total > 0 else { continue }
                let value = rates[turn.model, turn.driver]?.cost(tokens:tokens, writes:turn.writes, tier:turn.tier, perRequest:false)
                shares[i][turn.thread,default:ThreadShare(title:turn.title)].add(tokens.total,value)
            }
        }
        return ThreadReport(rows:result, windows:windows.indices.map {
            WindowUsage(windows[$0],shares:shares[$0],coverage:coverage[$0])
        }, links:links)
    }
}

private final class UsageLog {
    struct Entry {
        let session, turn, time: String
        let tokens: Tokens
        let writes: Int
    }
    private var entries = [String:Entry]()
    private var offset: UInt64 = 0
    private var inode: ino_t?

    static func segment(_ id: String) -> String {
        let trim = CharacterSet(charactersIn: "-_")
        let safe = id.lowercased().replacingOccurrences(of:"[^a-z0-9_]+", with:"-", options:.regularExpression)
            .trimmingCharacters(in:trim)
        let prefix = String(safe.prefix(80)).trimmingCharacters(in:trim)
        if id.utf16.count <= 80 { return prefix == "pending" ? "_pending" : prefix }
        let hash = SHA256.hash(data:Data(id.utf8)).prefix(8).map { String(format:"%02x",$0) }.joined()
        return prefix + "-" + hash
    }

    func update(directory: URL, thread: String) {
        let path = directory.appendingPathComponent("logs/provider/events.\(Self.segment(thread)).log")
        var info = stat()
        guard lstat(path.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
        if inode != info.st_ino || info.st_size < offset {
            if inode == nil {
                for i in (1...4).reversed() { _ = scan(path.appendingPathExtension(String(i)), from:0) }
            }
            inode = info.st_ino
            offset = 0
        }
        if info.st_size > offset { offset = scan(path, from:offset) }
    }

    private func scan(_ url: URL, from start: UInt64) -> UInt64 {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return start }
        let file = FileHandle(fileDescriptor:fd, closeOnDealloc:true)
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (try? file.seek(toOffset:start)) != nil,
              let data = try? file.read(upToCount: 12 << 20) else { return start }
        var pos = 0
        while let end = data[pos...].firstIndex(of:10) {
            if end - pos < 16384 { consume(data[pos..<end]) }
            pos = end + 1
        }
        return start + UInt64(pos)
    }

    private static let markers = ["\"thread/tokenUsage/updated\"", "\"message_delta\""].map { Data($0.utf8) }

    private func consume(_ line: Data) {
        // Discard non-usage records without decoding their contents.
        guard line.count > 34, Self.markers.contains(where: { line.range(of:$0) != nil }),
              let start = line.firstIndex(of:123),
              let root = try? JSONSerialization.jsonObject(with:line[start...]) as? [String:Any],
              let session = root["providerSessionId"] as? String,
              let event = root["event"] as? [String:Any],
              let body = event["payload"] as? [String:Any] else { return }
        let time = String(decoding:line.dropFirst().prefix(24),as:UTF8.self)
        if body["method"] as? String == "thread/tokenUsage/updated",
           let params = body["params"] as? [String:Any],
           let turn = params["turnId"] as? String,
           let usage = params["tokenUsage"] as? [String:Any],
           let total = usage["total"] as? [String:Any], let id = total["totalTokens"] as? Int,
           let last = usage["last"] as? [String:Any], let input = last["inputTokens"] as? Int,
           let output = last["outputTokens"] as? Int {
            let key = "\(session)/\(turn)/\(id)"
            guard entries[key] == nil else { return } // Codex can replay the last sample on resume.
            entries[key] = Entry(session:session, turn:turn, time:time,
                tokens:Tokens(input:input, cached:last["cachedInputTokens"] as? Int ?? 0, output:output),
                writes:last["cacheWriteInputTokens"] as? Int ?? 0)
        } else if body["type"] as? String == "stream_event", body["parent_tool_use_id"] as? String == nil,
                  let id = body["api_message_id"] as? String,
                  let delta = body["event"] as? [String:Any], delta["type"] as? String == "message_delta",
                  let usage = delta["usage"] as? [String:Any], let input = usage["input_tokens"] as? Int,
                  let output = usage["output_tokens"] as? Int {
            let cached = usage["cache_read_input_tokens"] as? Int ?? 0
            let writes = usage["cache_creation_input_tokens"] as? Int ?? 0
            entries[session + "/" + id] = Entry(session:session, turn:"", time:time,
                tokens:Tokens(input:input + cached + writes, cached:cached, output:output), writes:writes)
        }
    }

    func matches(session: String, turn: String, driver: String, start: String, end: String) -> [Entry] {
        guard !session.isEmpty, !start.isEmpty else { return [] }
        return entries.values.filter {
            $0.session == session && $0.time >= start &&
            (driver == "codex" ? !turn.isEmpty && $0.turn == turn :
                driver == "claudeAgent" && $0.turn.isEmpty && (end.isEmpty || $0.time <= end))
        }
    }
}

// The database is opened read-only and closed on every sample, so a running
// dashboard never pins T3's WAL or holds an old connection across restarts.
final class ThreadMonitor {
    private let queue = DispatchQueue(label:"dashboard.threads", qos:.utility)
    private let reader = ThreadReader(directory:FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".t3/userdata"))
    private let receive: (String,[String:URL]) -> Void
    private var timer: DispatchSourceTimer?
    var receiveReviews: ((String,[String:URL]) -> Void)?
    var receiveFlight: ((String) -> Void)?
    private let flight = InFlight(repository:UserDefaults.standard.string(forKey:"flightRepository") ?? "")
    private var showingFlight = false
    private var lastFlight = Date.distantPast
    private var priorReviews: String?

    func showFlight(_ enabled: Bool) {
        queue.async { [self] in
            showingFlight = enabled
            if enabled { lastFlight = .distantPast; sample() }
        }
    }
    private var prior: String?
    private var priorLinks = [String:URL]()
    private var failures = 0

    init(receive: @escaping (String,[String:URL]) -> Void) { self.receive = receive }

    private var windows = [UsageWindow]()

    private var personal = [CachedTurn]()

    func refresh(windows: [UsageWindow], personal: [CachedTurn]) {
        queue.async { [self] in
            self.windows = windows
            self.personal = personal
            if timer == nil {
                let source = DispatchSource.makeTimerSource(queue:queue)
                source.schedule(deadline:.now()+2, repeating:2, leeway:.milliseconds(200))
                source.setEventHandler { [weak self] in self?.sample() }
                source.resume()
                timer = source
            }
            sample(force:true)
        }
    }
    deinit { timer?.cancel() }

    private func sample(force: Bool = false) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reviews = Reviews.read(reader.directory)
        if let data = try? encoder.encode(reviews) {
            let json = String(decoding:data,as:UTF8.self)
            if force || priorReviews != json {
                priorReviews = json
                receiveReviews?(json,reviews.links)
            }
        }
        if showingFlight && (force || Date().timeIntervalSince(lastFlight) >= 15) {
            lastFlight = Date()
            if let data = try? encoder.encode(flight.read(reviews)) {
                receiveFlight?(String(decoding:data,as:UTF8.self))
            }
        }
        let value: String
        let links: [String:URL]
        do {
            let report = try reader.report(windows:windows, personal:personal)
            value = String(decoding:try encoder.encode(report),as:UTF8.self)
            links = report.links
            failures = 0
        } catch {
            failures += 1
            if !force && failures < 3 { return }
            value = "null"
            links = [:]
        }
        if force || value != prior || links != priorLinks {
            prior = value
            priorLinks = links
            receive(value,links)
        }
    }
}
