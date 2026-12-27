import Foundation

final class InFlight {
    struct Job: Codable {
        let schema: Int
        let run, preset, resource, state: String
        let target, commit: String?
        let snapshot: Bool?
        let started, updated: Double?

        func valid(_ now: Double) -> Bool {
            guard schema == 1, run.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,95}"),
                  preset.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,47}"),
                  target.map({ $0.matches("[A-Za-z0-9][A-Za-z0-9._/-]{0,79}") && !$0.contains("..") }) ?? true,
                  ["cpu","gpu"].contains(resource), commit?.isSHA == true, snapshot != nil,
                  let started, let updated, started > 0, started <= updated, updated <= now,
                  ["waiting","running","passed","failed","infrastructure-failure","interrupted"].contains(state)
            else { return false }
            return true
        }
    }

    struct Metal: Codable {
        struct Item: Codable {
            let id, title, state: String
            let detail: String?
        }
        let schema: Int
        let updated: Double
        let main: String
        let checked, result: String?
        let paused: Bool?
        let items: [Item]

        func valid(_ now: Double) -> Bool {
            func label(_ text: String?) -> Bool {
                guard let text else { return true }
                return text.matches(#"[\p{L}\p{N}][\p{L}\p{N} .,'’·()/#:+&%–—_-]{0,139}"#) &&
                    !text.contains(":/") && !text.contains("..") && !text.contains(" /") &&
                    !text.matches(".*[A-Za-z0-9_-]{32,}.*")
            }
            return schema == 1 && updated > 0 && updated <= now && main.isSHA &&
                (checked?.isSHA ?? true) && label(result) && items.count <= 256 &&
                Set(items.map(\.id)).count == items.count && items.allSatisfy {
                    $0.id.matches("[A-Za-z0-9_-]{1,48}") && label($0.title) && label($0.detail) &&
                    ["queued","running","passed","failed","blocked"].contains($0.state)
                }
        }
    }

    struct Snapshot: Encodable {
        var configured = false
        var name: String?
        var pulls: [[String:String]]?
        var revisions = [MainHistory.Revision]()
        var jobs = [Job]()
        var legacyBranches = [String:String]()
        var metal: Metal?
        var incomplete = false
        var poolAvailable = false
    }

    private struct Pool: Decodable {
        struct Session: Decodable {
            let state: String
            let owner, run, preset, hardware, worktree: String?
        }
        let sessions: [Session]
    }

    private let history = MainHistory()
    private let home: String
    private let repository: String
    init(repository: String, home: String = NSHomeDirectory()) {
        self.repository = repository
        self.home = home
    }

    func read(_ reviews: Reviews.Snapshot, now: Double = Date().timeIntervalSince1970) -> Snapshot {
        var result = Snapshot()
        guard repository.matches("[A-Za-z0-9-]+/[A-Za-z0-9][A-Za-z0-9._-]{0,99}"),
              let project = repository.split(separator:"/").last else { return result }
        result.configured = true
        result.name = project.replacingOccurrences(of:"-",with:" ").capitalized
        func safe(_ path: String) -> Bool {
            path.hasPrefix(home+"/") && !path.contains("/../") && !path.hasSuffix("/..") && !path.utf8.contains(0)
        }
        let projects = reviews.projects.filter { safe($0.value) && $0.value.hasSuffix("/"+project) }
        guard projects.count == 1, let (id,root) = projects.first else { return result }
        // The shared query orders by snapshot sync time, newest first.
        var seen = Set<String>()
        let fields = Set(["number","pullKey","state","title","base","head","stamp","mergedAt","draft","checks","decision"])
        result.pulls = reviews.pulls?.compactMap { row in
            guard row["projectID"] == id, row["repo"] == repository, row["host"] == "github.com",
                  let n = row["number"], n.matches("[1-9][0-9]{0,8}"), seen.insert(n).inserted else { return nil }
            return row.filter { fields.contains($0.key) && $0.value.utf8.count <= 1024 &&
                $0.value.rangeOfCharacter(from:.controlCharacters) == nil }
        }
        result.revisions = history.read(root)
        let roots = [root] + (reviews.roots[id] ?? []).filter { $0 != root && safe($0) }.sorted()
        var runs = [String:Job]()
        let decoder = JSONDecoder()
        var budget = 1024
        if roots.count > 512 { result.incomplete = true }
        for path in roots.prefix(512) {
            let dir = path+"/build/in-flight/"
            if let data = LocalFile.bytes(dir+"metal.json",limit:131072,privateOnly:true),
               let record = try? decoder.decode(Metal.self,from:data), record.valid(now),
               record.updated > (result.metal?.updated ?? 0) ||
                (record.updated == result.metal?.updated && record.paused == true) {
                result.metal = record
            }
            guard budget > 0 else { result.incomplete = true; continue }
            guard let files = LocalFile.names(dir+"colab",limit:budget) else { result.incomplete = true; continue }
            for name in files where name.hasSuffix(".json") {
                budget -= 1
                guard name.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,95}[.]json"),
                      let data = LocalFile.bytes(dir+"colab/"+name,limit:4096,privateOnly:true),
                      let job = try? decoder.decode(Job.self,from:data), job.run+".json" == name, job.valid(now)
                else { result.incomplete = true; continue }
                if job.updated! > runs[job.run]?.updated ?? 0 { runs[job.run] = job }
            }
        }
        let poolPath = home+"/.local/share/"+project+"-colab/"
        if let data = LocalFile.bytes(poolPath+"pool.json",limit:131072,privateOnly:true),
           let pool = try? decoder.decode(Pool.self,from:data), pool.sessions.count <= 128 {
            result.poolAvailable = true
            for session in pool.sessions where session.state == "busy" {
                guard let run = session.run, run.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,95}"),
                      let owner = session.owner, owner.matches("[0-9a-f]{16}"),
                      let preset = session.preset, preset.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,47}"),
                      let worktree = session.worktree, worktree.matches("[A-Za-z0-9._-]{1,128}"),
                      let checkout = roots.first(where:{ $0.hasSuffix("/"+worktree) }),
                      let hardware = session.hardware, hardware.hasSuffix("CPU") || hardware.hasSuffix("GPU"),
                      let lock = LocalFile.openFile(poolPath+"alive/"+owner,privateOnly:true),
                      flock(lock.fileDescriptor,LOCK_SH | LOCK_NB) == -1, errno == EWOULDBLOCK
                else { result.poolAvailable = false; continue }
                if runs[run] == nil {
                    if let branches = reviews.branches[checkout], branches.count == 1,
                       let branch = branches.first, branch.matches("[A-Za-z0-9][A-Za-z0-9._/-]{0,99}") {
                        result.legacyBranches[run] = branch
                    }
                    runs[run] = Job(schema:1,run:run,preset:preset,resource:hardware.hasSuffix("GPU") ? "gpu":"cpu",
                                    state:"running",target:nil,commit:nil,snapshot:nil,started:nil,updated:nil)
                }
            }
        }
        result.jobs = runs.values.sorted { $0.run < $1.run }
        return result
    }
}
