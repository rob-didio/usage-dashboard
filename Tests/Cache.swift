import Foundation

@main
struct TestCache {
    static func main() throws {
        if let id = UUID(uuidString: CommandLine.arguments.last ?? "") {
            guard let remote = EnvironmentCache(id).providers() else { print("Missing snapshot"); exit(1) }
            for p in remote {
                print(p.driver, p.remote, p.state, p.usageLimits?.windows.count ?? 0,
                      p.usageLimits?.unavailable?.reason ?? "", p.usageLimits?.checkedAt ?? "")
            }
            return
        }
        if CommandLine.arguments.contains("--live") {
            let cache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/caches")
            for p in try Provider.read(from: cache) {
                print(p.driver, p.state, p.usageLimits?.windows.count ?? 0, "windows")
            }
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: dir.appendingPathComponent(name))
        }
        let sample = """
        {"driver":"codex","instanceId":"custom","displayName":"Personal",
         "auth":{"status":"authenticated","email":"owner@example.org","workspaceId":"private-workspace"},
         "skills":["sensitive"], "usageLimits":{"checkedAt":"2026-12-14T16:00:00Z",
         "windows":[{"id":"primary","label":"Weekly","usedPercent":1.75}]}}
        """
        try write("custom.json",sample)
        try write("disabled.json",#"{"driver":"antigravity","instanceId":"two","enabled":false}"#)
        try write("unrelated.json",#"{"driver":"other","instanceId":"ignore"}"#)
        try write("broken.json","{")
        let items = try Provider.read(from: dir)
        precondition(items.count == 2 && items[0].state == "ready" && items[1].state == "Disabled in T3")
        precondition(items[0].usageLimits?.windows.first?.usedPercent == 1.75)
        precondition(items[0].identity != nil && items[1].identity == nil)
        let output = String(decoding:try JSONEncoder().encode(items),as:UTF8.self)
        for secret in ["owner@example.org","private-workspace","sensitive"] {
            precondition(!output.contains(secret))
        }
        try checkRemote(dir, sample)
        print("Provider cache checks passed")
    }

    static func checkRemote(_ directory: URL, _ sample: String) throws {
        let id = UUID()
        let target = id.uuidString.lowercased()
        let cache = EnvironmentCache(id)
        let name: [UInt8] = [0,1,4,1,1,36] + Array(target.data(using: .utf16BigEndian)!)
        func variable(_ n: Int) -> [UInt8] {
            n < 128 ? [UInt8(n)] : [UInt8(n & 127) | 128] + variable(n >> 7)
        }
        func entry(_ sequence: UInt8, _ payload: [UInt8]?, key: [UInt8]? = nil) -> [UInt8] {
            let key = key ?? name
            var batch = [sequence] + [UInt8](repeating:0,count:7) + [1,0,0,0]
            batch += [payload == nil ? 0 : 1] + variable(key.count) + key
            if let payload { batch += variable(payload.count) + payload }
            return batch
        }
        func fragment(_ kind: UInt8, _ bytes: [UInt8]) -> [UInt8] {
            [0,0,0,0,UInt8(bytes.count % 256),UInt8(bytes.count / 256),kind] + bytes
        }
        let snapshot = """
        {"schemaVersion":1,"environmentId":"\(target)","config":{"environment":{"environmentId":"\(target)"},"providers":[\(sample)]}}
        """
        let bytes = Array(snapshot.utf8)
        let n = bytes.count - 1
        var value: [UInt8] = [1,255,17,2]
        value += variable(bytes.count) + [244,UInt8(n % 256),UInt8(n / 256)] + bytes
        let first = entry(1,value)
        var log = fragment(2,Array(first.prefix(200))) + fragment(4,Array(first.dropFirst(200)))
        let file = directory.appendingPathComponent("000001.log")
        try Data(log).write(to:file)
        let result = cache.providers(in:directory)
        precondition(result?.first?.remote == true)
        precondition(result?.first?.instanceId == "personal/\(target)/custom")
        precondition(EnvironmentCache(UUID()).providers(in:directory) == nil)
        let changed = snapshot.replacingOccurrences(of: "1.75", with: "2.75")
        let rechecked = changed.replacingOccurrences(of: "16:00:00Z", with: "17:00:00Z")
        try checkMonitor(directory, id: id, json: sample, initial: log,
                         update: fragment(1,entry(2, [1] + Array(changed.utf8))),
                         recheck: fragment(1,entry(3, [1] + Array(rechecked.utf8))))
        // Only count settled usage from the selected environment, both
        // inline and via a numeric Blink wrapper in the adjacent blob store.
        let db = directory.appendingPathComponent("cache.leveldb")
        let blobs = directory.appendingPathComponent("cache.blob/1/01")
        for dir in [db,blobs] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true) }
        let thread = UUID().uuidString
        let threadKey = target + ":" + thread
        let suffix = variable(threadKey.utf16.count) + Array(threadKey.data(using:.utf16BigEndian)!)
        let key: [UInt8] = [0,1,3,1,1] + suffix
        let ref: [UInt8] = [0,1,3,3,1] + suffix
        let projection = """
        {"schemaVersion":7,"environmentId":"\(target)","threadId":"\(thread)","snapshot":{"projection":{
          "thread":{"id":"\(thread)","title":"Fixture"},"attempts":[],"runs":[],
          "providerThreads":[{"id":"p","driver":"codex","providerInstanceId":"custom"}],
          "messages":[{"text":"ignored"}],"providerTurns":[{"id":"t","providerThreadId":"p",
          "completedAt":"2026-01-01T12:00:00.000Z","turnTokenUsage":{"inputTokens":15,"outputTokens":1}}]}}}
        """
        let records = db.appendingPathComponent("000001.log")
        let usage = PersonalUsage()
        var batch = log + fragment(1,entry(4,[1] + Array(projection.utf8),key:key))
        try Data(batch).write(to:records)
        _ = cache.providers(in:db,usage:usage)
        precondition(usage.turns.count == 1 && usage.turns.first?.instance == "personal/\(target)/custom")
        let wrapped = projection.replacingOccurrences(of:"Fixture",with:"Wrapped").data(using:.utf16LittleEndian)!
        try wrapped.write(to:blobs.appendingPathComponent("103"))
        let mime = "application/vnd.blink-idb-value-wrapper"
        var meta: [UInt8] = [0] + variable(259) + variable(mime.count)
        meta += Array(mime.data(using:.utf16BigEndian)!) + variable(wrapped.count)
        batch += fragment(1,entry(5,[1,255,17,1] + variable(wrapped.count) + [0],key:key))
        batch += fragment(1,entry(6,meta,key:ref))
        try Data(batch).write(to:records)
        _ = cache.providers(in:db,usage:usage)
        precondition(usage.turns.count == 1 && usage.turns.first?.title == "Wrapped")
        let wrong = projection.replacingOccurrences(of:target,with:UUID().uuidString)
        batch += fragment(1,entry(7,[1] + Array(wrong.utf8),key:key))
        try Data(batch).write(to:records)
        _ = cache.providers(in:db,usage:usage)
        precondition(usage.turns.isEmpty)
        let missing = """
        {"schemaVersion":7,"environmentId":"\(target)","threadId":"\(thread)","snapshot":{"projection":{
          "thread":{"id":"\(thread)","title":"Hidden"},"attempts":[{"id":"a","runId":"r"}],
          "runs":[{"id":"r","modelSelection":{"model":"gemini-4-neon"}}],
          "providerThreads":[{"id":"p","driver":"antigravity","providerInstanceId":"ag"}],
          "providerTurns":[{"id":"done","providerThreadId":"p","completedAt":"2026-01-01T12:00:10.000Z",
            "turnTokenUsage":{"usageStatus":"unavailable","models":["gemini-4-neon-high"]}},
            {"id":"ongoing","providerThreadId":"p","startedAt":"2026-01-01T12:00:15.000Z","runAttemptId":"a"},
            {"id":"ongoing","providerThreadId":"p","startedAt":"2026-01-01T12:00:15.000Z","runAttemptId":"a"}]}}}
        """
        batch += fragment(1,entry(8,[1] + Array(missing.utf8),key:key))
        try Data(batch).write(to:records)
        _ = cache.providers(in:db,usage:usage)
        precondition(usage.turns.count == 2 && usage.turns.allSatisfy { $0.input == nil && $0.title.isEmpty })
        precondition(usage.turns[0].completed != nil && usage.turns[0].model == "gemini-4-neon-high")
        precondition(usage.turns[1].completed == nil && usage.turns[1].model == "gemini-4-neon")
        log += fragment(1,entry(2,nil))
        try Data(log).write(to:file)
        precondition(cache.providers(in:directory) == nil)
        log += fragment(1,entry(3,[1,255,17,2,8,1,0]))
        try Data(log).write(to:file)
        precondition(cache.providers(in:directory) == nil)
    }

    // These timeouts are far shorter than the 15-second fallback poll.
    static func checkMonitor(_ root: URL, id: UUID, json: String, initial: [UInt8],
                             update: [UInt8], recheck: [UInt8]) throws {
        let local = root.appendingPathComponent("local")
        let remote = root.appendingPathComponent("remote")
        for dir in [local, remote] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false) }
        let file = local.appendingPathComponent("codex.json")
        let log = remote.appendingPathComponent("000001.log")
        let changed = DispatchSemaphore(value: 0)
        var latest = ""
        let monitor = CacheMonitor(local: local, remote: remote) { value in
            latest = value.data
            changed.signal()
        }
        func verify(_ operation: String, expected: String, _ write: () throws -> Void) rethrows {
            let start = Date()
            try write()
            guard changed.wait(timeout: .now() + 3) == .success, latest.contains(expected) else {
                fatalError("No matching notification for \(operation)")
            }
            print(operation, Int(Date().timeIntervalSince(start) * 1000), "ms")
        }
        verify("Initial read",expected:"[]") { monitor.refresh(environment: id) }
        try verify("JSON creation",expected:"1.75") { try Data(json.utf8).write(to: file) }
        try verify("Atomic replacement",expected:"3.75") {
            try Data(json.replacingOccurrences(of:"1.75",with:"3.75").utf8).write(to:file, options:.atomic)
        }
        try verify("In-place update",expected:"4.75") {
            try Data(json.replacingOccurrences(of:"1.75",with:"4.75").utf8).write(to:file)
        }
        try verify("Log creation",expected:"1.75") { try Data(initial).write(to:log) }
        func append(_ record: [UInt8]) throws {
            let handle = try FileHandle(forWritingTo: log)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(record))
            try handle.close()
        }
        try verify("Log append",expected:"2.75") { try append(update) }
        // The linked environment can report the same quota after a long pause.
        try verify("Remote check time only",expected:"17:00:00Z") { try append(recheck) }
        try verify("Log rotation",expected:"1.75") {
            try FileManager.default.removeItem(at:log)
            try Data(initial).write(to:remote.appendingPathComponent("000002.log"))
        }
        try Data("{}".utf8).write(to:local.appendingPathComponent("other.json"))
        precondition(changed.wait(timeout:.now()+0.5) == .timedOut, "Unchanged providers triggered a redraw")
        withExtendedLifetime(monitor) {}
    }
}
