import Foundation
import SQLite3

@main struct ThreadTests {
    static func main() throws {
        let dir = URL(fileURLWithPath:".build",isDirectory:true).absoluteURL.appendingPathComponent(UUID().uuidString)
        let logs = dir.appendingPathComponent("logs/provider")
        try FileManager.default.createDirectory(at:logs,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let reader = ThreadReader(directory:dir)
        precondition((try? reader.report()) == nil)
        let path = dir.appendingPathComponent("statev2.sqlite").path
        precondition(!FileManager.default.fileExists(atPath:path))
        var db: OpaquePointer?
        precondition(sqlite3_open(path,&db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ query: String) {
            precondition(sqlite3_exec(db,query,nil,nil,nil) == SQLITE_OK, String(cString:sqlite3_errmsg(db)))
        }
        sql("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE orchestration_v2_projection_threads (thread_id,title,deleted_at,archived_at,payload_json);
        CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id,driver,provider_session_id,owner_node_id,provider_instance_id);
        CREATE TABLE orchestration_v2_projection_provider_turns (thread_id,provider_thread_id,started_at,completed_at,status,run_attempt_id,payload_json);
        CREATE TABLE orchestration_v2_projection_run_attempts (attempt_id,run_id);
        CREATE TABLE orchestration_v2_projection_runs (run_id,payload_json,provider_instance_id,thread_id,status,requested_at,completed_at);
        CREATE TABLE orchestration_v2_projection_subagents (thread_id,status,started_at,completed_at);
        INSERT INTO orchestration_v2_projection_threads VALUES
          ('a','A',NULL,NULL,'{}'), ('b','B',NULL,NULL,'{}'), ('c','C',NULL,NULL,'{}'), ('d','Deleted','yes',NULL,'{}');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES
          ('x','codex','private-session',NULL,'codex'), ('y','claudeAgent','other',NULL,'claudeAgent'), ('z','antigravity','ag',NULL,'ag');
        INSERT INTO orchestration_v2_projection_run_attempts VALUES ('attempt','run');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('run','{"modelSelection":{"model":"test-model","options":[{"id":"serviceTier","value":"priority"}]}}','codex',
           'a','running','2026-01-01T12:00:00.000Z',NULL);
        INSERT INTO orchestration_v2_projection_provider_turns VALUES
          ('a','x','2026-01-01T11:00:00.000Z','2026-01-01T11:01:00.000Z','completed',NULL,
          '{"turnTokenUsage":{"inputTokens":100,"cachedInputTokens":90,"outputTokens":20,"usageStatus":"complete"}}'),
          ('a','x','2026-01-01T12:00:00.000Z',NULL,'running','attempt',
          '{"nativeTurnRef":{"nativeId":"one"},"tokenUsage":{"usedTokens":9000}}'),
          ('b','y','2026-01-01T12:00:00.000Z',NULL,'running',NULL,'{}'),
          ('c','z','2026-01-01T12:00:00.000Z',NULL,'running',NULL,'{}'),
          ('d','z','2026-01-01T12:00:00.000Z',NULL,'running',NULL,'{}');
        """)
        let now = ISO8601DateFormatter().date(from:"2026-01-01T12:01:10Z")!
        func codex(_ time:String, _ id:Int) -> String {
            """
            [2026-01-01T12:00:\(time).000Z] NTIVE: {"providerSessionId":"private-session","event":{"payload":{"method":"thread/tokenUsage/updated","params":{"turnId":"one","tokenUsage":{"total":{"totalTokens":\(id)},"last":{"inputTokens":70,"cachedInputTokens":50,"outputTokens":10,"reasoningOutputTokens":2}}}}}}
            """ + "\n"
        }
        let a = logs.appendingPathComponent("events.a.log")
        try Data(codex("01",80).utf8).write(to:a.appendingPathExtension("1"))
        let event = codex("30",160)
        let ignored = codex("31",240).replacingOccurrences(of:"private-session",with:"unrelated")
            + codex("32",320).replacingOccurrences(of:"one",with:"two")
        try Data((event + event + ignored).utf8).write(to:a)
        let claude = """
        [2026-01-01T12:00:33.000Z] NTIVE: {"providerSessionId":"other","event":{"payload":{"type":"stream_event","parent_tool_use_id":null,"api_message_id":"msg","event":{"type":"message_delta","usage":{"input_tokens":4,"cache_read_input_tokens":70,"cache_creation_input_tokens":6,"output_tokens":15}}}}}
        """ + "\n"
        try Data((claude + claude).utf8).write(to:logs.appendingPathComponent("events.b.log"))
        let rows = try reader.report(now:now).rows
        precondition(rows.count == 3)
        let first = rows.first { $0.title == "A" }!
        precondition(first.model == "test-model" && first.turn == 160 && first.perMinute == 80)
        precondition(first.minuteTokens == Tokens(input:70,cached:50,output:10) && first.costPerMinute == nil)
        precondition(first.tokens == Tokens(input:240,cached:190,output:40))
        precondition(rows.first { $0.title == "B" }?.tokens == Tokens(input:80,cached:70,output:15))
        precondition(rows.first { $0.title == "C" }?.tokens == nil)
        let prices = """
        {"document":{
          "gemini/gemini-4-neon":{"input_cost_per_token":0.002,"cache_read_input_token_cost":0.0002,"output_cost_per_token":0.005},
          "gemini-4-neon-low":{"input_cost_per_token":0.001},
          "vertex_ai/gemini-4-neon":{"input_cost_per_token":0.009},
          "test-model":{"input_cost_per_token":0.001,"input_cost_per_token_priority":0.002,
            "cache_read_input_token_cost_priority":0.0002,"output_cost_per_token_priority":0.005},
          "claudeAgent":{"input_cost_per_token":0.001,"cache_read_input_token_cost":0.0001,
            "cache_creation_input_token_cost":0.002,"output_cost_per_token":0.003}
        }}
        """
        let rateFile = dir.appendingPathComponent("usage-model-rates.json")
        try Data(prices.utf8).write(to:rateFile)
        let providerJSON = """
        {"instanceId":"codex","driver":"codex","displayName":"Codex",
         "usageLimits":{"checkedAt":"2026-01-01T12:00:35.000Z","windows":[
         {"id":"primary","label":"Weekly","usedPercent":50,"windowDurationMins":10080,
          "resetsAt":"2026-01-08T12:00:10.000Z"}]}}
        """
        let provider = try JSONDecoder().decode(Provider.self,from:Data(providerJSON.utf8))
        let windows = UsageWindow.current([provider])
        precondition(windows.count == 1 && windows[0].start == "2026-01-01T12:00:10.000Z")
        let fable = UsageWindow(instance:"work",driver:"claudeAgent",id:"seven_day_fable",
            reset:"",checked:"",start:"",end:"")
        precondition(fable.matches(instance:"work",driver:"claudeAgent",model:"claude-fable-5-2"))
        precondition(!fable.matches(instance:"work",driver:"claudeAgent",model:"claude-opus-5-5"))
        precondition(!fable.matches(instance:"other",driver:"claudeAgent",model:"claude-fable-5-2"))
        let remoteWindow = UsageWindow.current([provider.fromPersonalMac("personal-test")])
        let remoteTurn = CachedTurn(thread:"r",title:"Remote only",instance:"personal/personal-test/codex",
            driver:"codex",model:"test-model",tier:"priority",completed:"2026-01-01T12:00:25.000Z",
            input:70,cached:50,writes:0,output:10)
        let report = try reader.report(now:now, windows:windows + remoteWindow, personal:[remoteTurn])
        precondition(report.windows[1].threads.map(\.title) == ["Remote only"])
        precondition(!report.rows.contains { $0.title == "Remote only" })
        let priced = report.rows
        let shares = report.windows[0].threads
        precondition(shares.count == 1 && shares[0].title == "A" && shares[0].tokens == 80)
        precondition(abs(shares[0].cost! - 0.1) < 1e-9)
        let thread = priced.first { $0.title == "A" }!
        precondition(abs(thread.totalCost! - 0.2) < 1e-9 && thread.costPartial)
        precondition(abs(priced.first { $0.title == "B" }!.totalCost! - 0.068) < 1e-9)
        precondition(abs(priced.first { $0.title == "A" }!.costPerMinute! - 0.10) < 1e-9)
        precondition(abs(priced.first { $0.title == "B" }!.costPerMinute! - 0.068) < 1e-9)
        precondition(priced.first { $0.title == "C" }?.costPerMinute == nil)
        let rate = ModelRate(["input_cost_per_token":1.0, "input_cost_per_token_above_1k_tokens":2.0])
        precondition(rate.cost(tokens:Tokens(input:1000,cached:0,output:0),writes:0,tier:"") == 1000)
        precondition(rate.cost(tokens:Tokens(input:1001,cached:0,output:0),writes:0,tier:"default") == 2002)
        precondition(rate.cost(tokens:first.tokens!,writes:0,tier:"priority") == nil)
        precondition(rate.cost(tokens:first.tokens!,writes:0,tier:"") == nil)
        let encoded = String(decoding:try JSONEncoder().encode(rows),as:UTF8.self)
        precondition(!encoded.contains("private-session") && !encoded.contains("nativeTurn"))
        let handle = try FileHandle(forWritingTo:a)
        try handle.seekToEnd()
        let next = Data(codex("50",240).utf8)
        try handle.write(contentsOf:next.dropLast())
        let waiting = try reader.report(now:now).rows
        precondition(waiting.first { $0.title == "A" }?.turn == 160)
        try handle.write(contentsOf:next.suffix(1))
        try handle.close()
        let updated = try reader.report(now:now).rows
        precondition(updated.first { $0.title == "A" }?.perMinute == 160)
        precondition(abs(updated.first { $0.title == "A" }!.costPerMinute! - 0.20) < 1e-9)
        let quiet = try reader.report(now:now.addingTimeInterval(60)).rows
        precondition(quiet.first { $0.title == "A" }?.perMinute == 0)
        precondition(quiet.first { $0.title == "A" }?.costPerMinute == 0)
        // Price historical input at the request tier, never the aggregate
        // context tier. Separate a crossing turn at both window edges.
        sql("""
        UPDATE orchestration_v2_projection_provider_turns SET run_attempt_id='attempt' WHERE thread_id='a';
        """)
        let full = try reader.report(now:now,windows:windows)
        let aRow = full.rows.first { $0.title == "A" }!
        precondition(abs(aRow.totalCost! - (0.3 + 0.02 + 0.018 + 0.1)) < 1e-9 && !aRow.costPartial)
        precondition(full.windows[0].threads[0].tokens == 80)
        // Local selections use the base model. Linked snapshots report the
        // thinking level, which shares the same cached Gemini rate.
        sql("""
        UPDATE orchestration_v2_projection_provider_turns SET status='completed',
          started_at='2026-01-01T12:00:15.000Z', completed_at='2026-01-01T12:00:25.000Z',
          payload_json='{"turnTokenUsage":{"models":["gemini-4-neon"],"inputTokens":70,"cachedInputTokens":50,"outputTokens":10,"usageStatus":"complete"}}'
          WHERE thread_id='c';
        """)
        let google = ["ag","personal/test/ag"].map {
            UsageWindow(instance:$0,driver:"antigravity",id:"gemini-weekly",reset:"",checked:"",
                        start:windows[0].start,end:windows[0].end)
        }
        let linked = ["high","xhigh"].map {
            CachedTurn(thread:$0,title:$0,instance:"personal/test/ag",driver:"antigravity",
                       model:"gemini-4-neon-" + $0,tier:"",completed:"2026-01-01T12:00:25.000Z",
                       input:70,cached:50,writes:0,output:10)
        }
        func gap(_ time: String, finished: Bool = true, model: String = "gemini-4-neon") -> CachedTurn {
            CachedTurn(thread:"unknown",title:"",instance:"personal/test/ag",driver:"antigravity",
                       model:model,tier:"",completed:finished ? time : nil,
                       input:nil,cached:0,writes:0,output:nil,started:time)
        }
        let gaps = [gap("2026-01-01T12:00:25.000Z"),gap("2026-01-01T12:00:30.000Z",finished:false),
                    gap("2026-01-01T12:00:31.000Z",model:"claude"),gap("2026-01-01T12:00:36.000Z"),
                    gap("2026-01-01T12:00:09.000Z",finished:false)]
        let gemini = try reader.report(now:now,windows:google,personal:linked + gaps)
        precondition(gemini.windows[0].coverage?.unavailable == 0 && gemini.windows[0].coverage?.counted == 1)
        let cached = gemini.windows[1].coverage!
        precondition(cached.counted == 2 && cached.unavailable == 1 && cached.unfinished == 1)
        precondition(gemini.windows.map { $0.threads.count } == [1,2])
        for window in gemini.windows {
            for share in window.threads { precondition(abs(share.cost! - 0.1) < 1e-9) }
        }
        var rates = ModelRates()
        rates.update(directory:dir,models:["gemini-4-neon-low","gemini-4-neon-high","gemini-4-neon-unknown"])
        precondition(rates["gemini-4-neon-high","codex"] == nil)
        precondition(rates["gemini-4-neon-unknown","antigravity"] == nil)
        precondition(rates["gemini-4-neon-low","antigravity"]?.cost(
            tokens:Tokens(input:1,cached:0,output:0),writes:0,tier:"") == 0.001)
        try FileManager.default.removeItem(at:rateFile)
        let unpriced = try reader.report(now:now).rows
        precondition(unpriced.first { $0.title == "A" }?.costPerMinute == nil)
        sql("""
        UPDATE orchestration_v2_projection_provider_turns SET status='completed', completed_at='2026-01-01T12:01:10.000Z',
          payload_json='{"nativeTurnRef":{"nativeId":"one"},"turnTokenUsage":{"inputTokens":211,"cachedInputTokens":150,"outputTokens":30,"usageStatus":"complete"}}'
          WHERE thread_id='a' AND status='running';
        UPDATE orchestration_v2_projection_runs SET status='completed', completed_at='2026-01-01T12:01:10.000Z' WHERE run_id='run';
        """)
        let settled = try reader.report(now:now).rows.first { $0.title == "A" }!
        precondition(!settled.running && settled.turn == 241 && settled.tokens?.total == 361)
        // The recent list is capped independently of the breakdown. An
        // archived thread still contributed to the current quota.
        for i in 0..<12 {
            sql("""
            INSERT INTO orchestration_v2_projection_threads VALUES ('old\(i)','Older',NULL,NULL,'{}');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES
              ('old\(i)','x','2026-01-01T12:00:15.000Z','2026-01-01T12:00:20.000Z','completed',NULL,
              '{"turnTokenUsage":{"inputTokens":10,"outputTokens":5,"usageStatus":"complete"}}');
            """)
        }
        sql("UPDATE orchestration_v2_projection_threads SET archived_at='yes' WHERE thread_id='old1'")
        let all = try reader.report(now:now, windows:windows)
        precondition(all.rows.filter { !$0.running }.count == 10)
        precondition(all.windows[0].threads.count == 13)
        precondition(all.windows[0].threads.map(\.tokens).reduce(0,+) == 12*15 + 80)
        sql("""
        INSERT INTO orchestration_v2_projection_threads VALUES
          ('coordinator','Top-level coordinator',NULL,NULL,
           '{"modelSelection":{"model":"test-model"},"lineage":{"rootThreadId":"coordinator"}}'),
          ('subtask','Delegated thread',NULL,NULL,
           '{"lineage":{"rootThreadId":"coordinator","parentThreadId":"coordinator","relationshipToParent":"subagent"}}'),
          ('queued','Queued top-level thread',NULL,NULL,'{}'),
          ('bad?prompt=start','Invalid destination',NULL,NULL,'{}'),
          ('waiting','Waiting top-level thread',NULL,NULL,'{}'),
          ('step','Workflow step',NULL,NULL,'{"lineage":{"workflowStep":true}}'),
          ('remote-delegate','Remote delegate',NULL,NULL,'{"delegatedFrom":{}}');
        INSERT INTO orchestration_v2_projection_runs VALUES
          ('r0','{}','codex','coordinator','completed','2026-01-01T11:00:00.000Z','2026-01-01T11:01:00.000Z'),
          ('r1','{}','codex','queued','queued','2026-01-01T12:00:27.000Z',NULL),
          ('r2','{}','codex','waiting','waiting','2026-01-01T12:00:28.000Z',NULL),
          ('r3','{}','codex','step','running','2026-01-01T12:00:29.000Z',NULL),
          ('r4','{}','codex','remote-delegate','running','2026-01-01T12:00:30.000Z',NULL),
          ('r5','{}','codex','bad?prompt=start','queued','2026-01-01T12:00:30.000Z',NULL);
        INSERT INTO orchestration_v2_projection_subagents VALUES
          ('coordinator','completed','2026-01-01T11:00:00.000Z','2026-01-01T11:01:00.000Z'),
          ('subtask','running','2026-01-01T12:00:31.000Z',NULL);
        INSERT INTO orchestration_v2_projection_provider_turns VALUES
          ('subtask','x','2026-01-01T12:00:21.000Z','2026-01-01T12:00:25.000Z','completed',NULL,
           '{"turnTokenUsage":{"inputTokens":25,"outputTokens":5,"usageStatus":"complete"}}'),
          ('subtask','x','2026-01-01T12:00:30.000Z',NULL,'running',NULL,'{}');
        """)
        let orchestration = try reader.report(now:now, windows:windows)
        let coordinator = orchestration.rows.first { $0.title == "Top-level coordinator" }!
        precondition(coordinator.running && coordinator.activity == .agentsWorking &&
            coordinator.model == "test-model" && coordinator.tokens == nil)
        precondition(coordinator.threadKey == nil && orchestration.links.isEmpty)
        precondition(orchestration.rows.first { $0.title == "Queued top-level thread" }?.activity == .queued)
        precondition(orchestration.rows.first { $0.title == "Waiting top-level thread" }?.activity == .waiting)
        precondition(!orchestration.rows.contains { ["Workflow step","Delegated thread","Remote delegate"].contains($0.title) })
        precondition(orchestration.rows.filter { !$0.running }.count == 10)
        precondition(orchestration.windows[0].threads.first { $0.title == "Delegated thread" }?.tokens == 30)
        sql("""
        UPDATE orchestration_v2_projection_subagents SET status='completed', completed_at='2026-01-01T12:01:10.000Z'
          WHERE thread_id='subtask';
        """)
        let finished = try reader.report(now:now)
        precondition(!finished.rows.contains { $0.title == "Top-level coordinator" || $0.title == "Delegated thread" })
        let env = UUID().uuidString.lowercased()
        try env.write(to:dir.appendingPathComponent("environment-id"),atomically:true,encoding:.utf8)
        let availableLinks = try reader.report(now:now)
        precondition(availableLinks.rows.first { $0.title == "Queued top-level thread" }?.threadKey == "t:queued")
        precondition(availableLinks.links["t:queued"]?.absoluteString == "t3code://threads/\(env)/queued")
        precondition(availableLinks.rows.first { $0.title == "Invalid destination" }?.threadKey == nil)
        precondition(availableLinks.links["t:bad?prompt=start"] == nil && availableLinks.links["t:subtask"] == nil)
        let webReport = String(decoding:try JSONEncoder().encode(availableLinks),as:UTF8.self)
        precondition(webReport.contains("t:queued") && !webReport.contains("t3code:"))
        for bad in ["../new","a?prompt=x","a#x","a%2fb","a%3fprompt","a\n",""] {
            precondition(Reviews.threadURL(bad,environment:env) == nil)
        }
        precondition(Reviews.threadURL("safe",environment:"../new") == nil)
        let delegated = Reviews.threadURL("thread:task%3Aid",environment:env)!
        precondition(delegated.absoluteString == "t3code://threads/\(env)/thread%3Atask%253Aid")
        let url = "https://github.com/sample/project/pull/7"
        for bad in [url+"?a",url+"/",url+"#b","https://github.com.evil/sample/project/pull/7",
                    "https://github.com@evil/sample/project/pull/7","file:///tmp","javascript:x"] {
            precondition(Reviews.pullURL(["url":bad,"repo":"sample/project","number":"7","host":"github.com"]) == nil)
        }
        precondition(Reviews.read(dir).requests == nil)
        sql("""
        ALTER TABLE orchestration_v2_projection_threads ADD COLUMN project_id;
        ALTER TABLE orchestration_v2_projection_threads ADD COLUMN updated_at;
        ALTER TABLE orchestration_v2_projection_threads ADD COLUMN created_at;
        CREATE TABLE projection_projects(project_id,title,deleted_at,archived_at,workspace_root);
        INSERT INTO projection_projects VALUES ('p','Demo',NULL,NULL,'\(dir.path)');
        CREATE TABLE orchestration_v2_projection_runtime_requests(runtime_request_id,thread_id,kind,status,resolved_at,created_at);
        INSERT INTO orchestration_v2_projection_runtime_requests VALUES
          ('first','abc','command','pending',NULL,'now'),('second','abc','user_input','pending',NULL,'now'),
          ('third','abc','file-change','resolved','then','then'),('fourth','old1','permission','pending',NULL,'then');
        UPDATE orchestration_v2_projection_threads SET project_id='p' WHERE thread_id='old1';
        INSERT INTO orchestration_v2_projection_threads VALUES ('abc','Example',NULL,NULL,
          '{"pullRequests":[{"url":"\(url)","repository":"sample/project","host":"github.com","number":7,
          "snapshot":{"state":"open","isDraft":true,"checksState":"passing"}}]}','p','now','then');
        """)
        let reviews = Reviews.read(dir)
        precondition(reviews.threads?.count == 1 && reviews.threads?.first?["projectID"] == "p")
        precondition(Set(reviews.requests?.compactMap { $0["requestID"] } ?? []) == ["first","second"])
        precondition(reviews.requests?.count == 2 && reviews.pulls?.count == 1)
        precondition(reviews.pulls?.first?["decision"] == nil && reviews.pulls?.first?["draft"] == "1")
        precondition(reviews.links.count == 2 && reviews.links.values.contains(URL(string:url)!))
        let gateFolder = dir.appendingPathComponent(".usage-dashboard-gates")
        try FileManager.default.createDirectory(at:gateFolder,withIntermediateDirectories:true)
        let handoff = gateFolder.appendingPathComponent("owner.json")
        let gate: [String:Any] = ["project":"p","thread":"abc","key":"plan","kind":"mandatory-owner",
            "state":"pending","rule":"Plan rule","decision":"Start?","created":Int(Date().timeIntervalSince1970)]
        func checkGates(_ changes: [[String:Any]]) throws -> Reviews.Snapshot {
            let data = try JSONSerialization.data(withJSONObject:changes.map { gate.merging($0) { _,new in new } })
            try data.write(to:handoff)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:handoff.path)
            return Reviews.read(dir)
        }
        let older = try checkGates([["created":Int(Date().timeIntervalSince1970)-30*86400]])
        precondition(older.gates.count == 1)
        let registered = try checkGates([[:],[:],["key":"merge","pr":"sample/project#7"]])
        precondition(registered.gates.count == 2 && registered.gates.allSatisfy { $0["threadKey"] == "t:abc" })
        precondition(registered.gates.filter { $0["pullKey"] != nil }.count == 1)
        for change: [String:Any] in [["project":"other"],["thread":"old1"],["kind":"agent"],["rule":" "],
             ["created":0],["state":"resolve"],["state":"withdraw"],["pr":"sample/project#8"]] {
            let rejected = try checkGates([change])
            precondition(rejected.gates.isEmpty)
        }
        sql("UPDATE orchestration_v2_projection_threads SET payload_json=replace(payload_json,'open','merged') WHERE thread_id='abc'")
        let closed = try checkGates([["pr":"sample/project#7"]])
        precondition(closed.gates.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions:0o644],ofItemAtPath:handoff.path)
        precondition(Reviews.read(dir).gateWarning)
        try testInFlight(dir)
        print("Review projections and safe external destinations passed")
        print("Thread costs, quota windows, model filters, live usage and settlement passed")
    }
}
