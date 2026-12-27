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
        var branches = [String:String]()
        var line: [Place]?
        var metal: Metal?
        var incomplete = false
        var poolAvailable = false
    }

    struct Place: Encodable {
        let run: String
        let deadline: Double
    }

    private struct Pool: Decodable {
        struct Entry: Decodable {
            let run, preset, owner, worktree: String
            let state, hardware: String?
            let deadline: Double?
        }
        // Older writers omit line. One malformed place must not hide busy slots.
        struct Row: Decodable {
            let entry: Entry?
            init(from decoder: Decoder) { entry = try? Entry(from:decoder) }
        }
        let sessions: [Row]
        let line: [Row]?
        enum CodingKeys: CodingKey { case sessions, line }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy:CodingKeys.self)
            sessions = try fields.decode([Row].self,forKey:.sessions)
            line = try? fields.decode([Row].self,forKey:.line)
        }
    }

    private func branch(_ root: String, _ reviews: Reviews.Snapshot) -> String? {
        guard let branches = reviews.branches[root], branches.count == 1,
              let name = branches.first, name.matches("[A-Za-z0-9][A-Za-z0-9._/-]{0,99}") else { return nil }
        return name
    }

    private func readPool(_ path: String, now: Double, roots: [String], reviews: Reviews.Snapshot,
                          runs: inout [String:Job], result: inout Snapshot) {
        guard let data = LocalFile.bytes(path+"pool.json",limit:131072,privateOnly:true),
              let pool = try? JSONDecoder().decode(Pool.self,from:data), pool.sessions.count <= 128 else { return }
        result.poolAvailable = true
        func live(_ entry: Pool.Entry) -> Bool {
            guard entry.run.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,95}"),
                  entry.preset.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,47}"),
                  entry.owner.matches("[0-9a-f]{16}"),
                  entry.worktree.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,127}"),
                  let lock = LocalFile.openFile(path+"alive/"+entry.owner,privateOnly:true) else { return false }
            return flock(lock.fileDescriptor,LOCK_SH | LOCK_NB) == -1 && errno == EWOULDBLOCK
        }
        func record(_ entry: Pool.Entry, resource: String, state: String) {
            // A worktree label is a lookup key only. Never open a path from the pool.
            let matches = roots.filter { $0.hasSuffix("/"+entry.worktree) }
            if matches.count == 1 { result.branches[entry.run] = branch(matches[0],reviews) }
            let note = runs[entry.run].flatMap { job in
                job.resource == resource && now - (job.updated ?? 0) <= 120 &&
                    ["waiting","running"].contains(job.state) ? job : nil
            }
            // The lock independently confirms activity. Only the note supplies
            // revision and start time. Never infer elapsed time from a deadline.
            runs[entry.run] = Job(schema:1,run:entry.run,preset:entry.preset,resource:resource,
                state:state,target:note?.target,commit:note?.commit,snapshot:note?.snapshot,
                started:note?.started,updated:nil)
        }
        for row in pool.sessions {
            guard let entry = row.entry, entry.state == "busy" else { continue }
            guard let hardware = entry.hardware, hardware.hasSuffix("CPU") || hardware.hasSuffix("GPU"),
                  live(entry) else { result.poolAvailable = false; continue }
            record(entry,resource:hardware.hasSuffix("GPU") ? "gpu":"cpu",state:"running")
        }
        guard let line = pool.line, line.count <= 512 else { return }
        result.line = []
        var seen = Set<String>(), inactive = Set<String>()
        for row in line {
            guard let entry = row.entry, let deadline = entry.deadline else { continue }
            guard deadline >= now, live(entry) else {
                inactive.insert(entry.run)
                continue
            }
            guard seen.insert(entry.run).inserted else { continue }
            if let job = runs[entry.run], job.state == "running",
               job.updated.map({ now - $0 <= 120 }) ?? true { continue }
            record(entry,resource:"gpu",state:"waiting")
            result.line?.append(Place(run:entry.run,deadline:deadline))
        }
        // A final heartbeat can outlive a waiter. Do not resurrect a dead
        // place as an unranked wait, or erase a newer running/finished record.
        for run in inactive.subtracting(seen) where runs[run]?.state == "waiting" && runs[run]?.resource == "gpu" {
            runs[run] = nil
            result.branches[run] = nil
        }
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
                if job.updated! > runs[job.run]?.updated ?? 0 {
                    runs[job.run] = job
                    result.branches[job.run] = branch(path,reviews)
                }
            }
        }
        let poolPath = home+"/.local/share/"+project+"-colab/"
        readPool(poolPath,now:now,roots:roots,reviews:reviews,runs:&runs,result:&result)
        result.jobs = runs.values.sorted { $0.run < $1.run }
        return result
    }
}
