import Foundation
import SQLite3

struct Reviews {
    struct Snapshot: Encodable {
        var threads: [[String:String]]?
        var requests: [[String:String]]?
        var pulls: [[String:String]]?
        var gates = [[String:String]]()
        var gateWarning = false
        var links = [String:URL]()
        // Local-only metadata, never included in the Reviews payload.
        var roots = [String:Set<String>]()
        var projects = [String:String]()
        var branches = [String:Set<String>]()
        enum CodingKeys: CodingKey { case requests, pulls, threads, gates, gateWarning }
    }

    static func threadURL(_ id: String, environment: String) -> URL? {
        guard let uuid = UUID(uuidString:environment), environment.count == 36,
              id.range(of:#"\A(?:[A-Za-z0-9_:-]|%3[Aa]){1,512}\z"#,options:.regularExpression) != nil,
              let segment = id.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else { return nil }
        return URL(string:"t3code://threads/\(uuid.uuidString.lowercased())/\(segment)")
    }

    static func pullURL(_ row: [String:String]) -> URL? {
        guard row["host"] == "github.com", let repo = row["repo"],
              repo.range(of:#"\A[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+\z"#,options:.regularExpression) != nil,
              ![".",".."].contains(String(repo.split(separator:"/")[1])),
              let number = Int(row["number"] ?? ""), number > 0 else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "github.com"
        parts.path = "/\(repo)/pull/\(number)"
        guard let url = parts.url, url.absoluteString == row["url"] else { return nil }
        return url
    }

    static func read(_ directory: URL, flightOnly: Bool = false) -> Snapshot {
        var result = Snapshot()
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(directory.appendingPathComponent("statev2.sqlite").path, &db,
                              SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { return result }
        sqlite3_busy_timeout(db, 150)
        let environment = flightOnly ? "" : (try? String(contentsOf:directory.appendingPathComponent("environment-id"),
                                       encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        func rows(_ sql: String) -> [[String:String]]? {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            var output = [[String:String]]()
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_DONE: return output
                case SQLITE_ROW:
                    var row = [String:String]()
                    for i in 0..<sqlite3_column_count(stmt) {
                        if let text = sqlite3_column_text(stmt,i) {
                            row[String(cString:sqlite3_column_name(stmt,i))] = String(cString:text)
                        }
                    }
                    if let id = row["id"], let url = threadURL(id,environment:environment) {
                        row["threadKey"] = "t:" + id
                        result.links["t:" + id] = url
                    }
                    if let url = pullURL(row) {
                        let key = "p:" + url.path
                        row["pullKey"] = key
                        result.links[key] = url
                    }
                    row.removeValue(forKey:"url")
                    output.append(row)
                default: return nil
                }
            }
        }
        let fields = flightOnly ? "t.project_id AS projectID" :
            "t.project_id AS projectID, p.title AS project, t.thread_id AS id, t.title AS thread"
        let source = """
        FROM orchestration_v2_projection_threads t
        JOIN projection_projects p ON p.project_id=t.project_id
          AND p.deleted_at IS NULL AND p.archived_at IS NULL
          AND t.deleted_at IS NULL AND t.archived_at IS NULL
        """
        if !flightOnly {
            result.threads = rows("""
            SELECT \(fields) \(source) ORDER BY p.title, t.created_at DESC, t.thread_id
            """)
            result.requests = rows("""
            SELECT \(fields), r.runtime_request_id AS requestID, r.kind, r.created_at AS stamp
            \(source) JOIN orchestration_v2_projection_runtime_requests r ON r.thread_id=t.thread_id
            WHERE r.status='pending' AND r.resolved_at IS NULL ORDER BY r.created_at DESC
            """)
        }
        // Select only structured fields. Never inspect request payloads, messages or plan text.
        result.pulls = rows("""
        SELECT \(fields), j.value->>'$.host' AS host, j.value->>'$.repository' AS repo,
          j.value->>'$.number' AS number, j.value->>'$.url' AS url,
          j.value->>'$.snapshot.state' AS state, j.value->>'$.snapshot.title' AS title,
          j.value->>'$.snapshot.syncedAt' AS stamp, j.value->>'$.snapshot.isDraft' AS draft,
          j.value->>'$.snapshot.baseBranch' AS base, j.value->>'$.snapshot.headBranch' AS head,
          j.value->>'$.snapshot.mergedAt' AS mergedAt,
          j.value->>'$.snapshot.reviewDecision' AS decision, j.value->>'$.snapshot.checksState' AS checks
        \(source) JOIN json_each(t.payload_json,'$.pullRequests') j
        WHERE j.value->>'$.source' IS NOT 'stack-dismissed'
        ORDER BY stamp DESC, t.updated_at DESC, t.thread_id
        """)
        if let roots = rows("""
            SELECT \(fields), coalesce(json_extract(t.payload_json,'$.worktreePath'),p.workspace_root) AS root,
              t.payload_json->>'$.branch' AS branch
            \(source)
            """) {
            if flightOnly {
                for row in roots {
                    if let id = row["projectID"], let root = row["root"] {
                        result.roots[id,default:[]].insert(root)
                        if let branch = row["branch"] { result.branches[root,default:[]].insert(branch) }
                    }
                }
            } else { readGates(roots,into:&result) }
        } else { result.gateWarning = true }
        if flightOnly {
            for row in rows("SELECT project_id AS projectID, workspace_root AS root FROM projection_projects WHERE deleted_at IS NULL AND archived_at IS NULL") ?? [] {
                if let id = row["projectID"], let root = row["root"] { result.projects[id] = root }
            }
        }
        return result
    }

    private struct Gate: Decodable {
        let project, thread, key, kind, state, rule, decision: String
        let pr: String?
        let created: Int
    }

    private static func readGates(_ scoped: [[String:String]], into result: inout Snapshot) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        let now = Int(Date().timeIntervalSince1970)
        for (root, rows) in Dictionary(grouping:scoped, by: { $0["root"] ?? "" }) {
            guard root.hasPrefix(home), !root.contains("/../"), !root.hasSuffix("/..") else { continue }
            let path = root + "/.usage-dashboard-gates/owner.json"
            let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else {
                if errno != ENOENT && errno != ENOTDIR { result.gateWarning = true }
                continue
            }
            let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == getuid(), info.st_mode & 0o777 == 0o600, info.st_nlink == 1,
                  info.st_size <= 524288, let data = try? file.read(upToCount:524289),
                  data.count <= 524288, let gates = try? JSONDecoder().decode([Gate].self,from:data)
            else { result.gateWarning = true; continue }
            var seen = Set<[String]>()
            for gate in gates.reversed() {
                guard seen.insert([gate.project,gate.thread,gate.key]).inserted,
                      gate.kind == "mandatory-owner", gate.state == "pending",
                      gate.created > 0, gate.created <= now,
                      gate.key.range(of:#"\A[A-Za-z0-9][A-Za-z0-9._-]{0,79}\z"#,options:.regularExpression) != nil,
                      [gate.rule,gate.decision].allSatisfy({ !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
                          $0.count <= 200 && $0.rangeOfCharacter(from:.controlCharacters) == nil }),
                      var row = rows.first(where: { $0["id"] == gate.thread && $0["projectID"] == gate.project }),
                      row["threadKey"] != nil else { continue }
                row.removeValue(forKey:"root")
                row.removeValue(forKey:"branch")
                if let pr = gate.pr {
                    let matches = (result.pulls ?? []).filter {
                        $0["projectID"] == gate.project && $0["host"] == "github.com" &&
                        ($0["repo"] ?? "") + "#" + ($0["number"] ?? "") == pr
                    }
                    guard matches.first?["state"] == "open",
                          let key = matches.first(where: { $0["id"] == gate.thread })?["pullKey"] else { continue }
                    row["pullKey"] = key
                    row["pr"] = pr
                }
                row["rule"] = gate.rule
                row["decision"] = gate.decision
                row["key"] = gate.key
                row["stamp"] = ISO8601DateFormatter().string(from:Date(timeIntervalSince1970:Double(gate.created)))
                result.gates.append(row)
            }
        }
        result.gates.sort { ($0["stamp"]!, $0["id"]!, $0["key"]!) > ($1["stamp"]!, $1["id"]!, $1["key"]!) }
    }
}
