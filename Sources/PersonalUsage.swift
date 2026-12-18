import Foundation

// T3 desktop also stores partial thread snapshots for connected environments.
// Decode only identifiers, titles, model selection, timestamps and settled
// usage or missing counters. Ignore messages, tool results and other fields.
struct CachedTurn: Equatable {
    let thread, title, instance, driver, model, tier: String
    let completed: String?
    let input: Int?, cached: Int, writes: Int, output: Int?
    var started: String?
    var partial = false
}

struct PersonalProjection: Decodable {
    private struct Snapshot: Decodable {
        struct Projection: Decodable {
            struct Thread: Decodable { let id, title: String; let deletedAt: String? }
            struct ProviderThread: Decodable {
                let id, driver, providerInstanceId: String
                let ownerNodeId: String?
            }
            struct Turn: Decodable {
                struct Usage: Decodable {
                    let inputTokens, cachedInputTokens, cacheCreationTokens, outputTokens: Int?
                    let models: [String]?
                    let usageStatus: String?
                }
                let id, providerThreadId: String
                let startedAt, completedAt, model, runAttemptId: String?
                let turnTokenUsage: Usage?
            }
            struct Run: Decodable {
                struct Selection: Decodable {
                    struct Option: Decodable {
                        let id: String
                        let tier: String?
                        enum Keys: String, CodingKey { case id, value }
                        init(from decoder: Decoder) throws {
                            let fields = try decoder.container(keyedBy:Keys.self)
                            id = try fields.decode(String.self,forKey:.id)
                            if id == "serviceTier" { tier = try? fields.decode(String.self,forKey:.value) }
                            else if id == "fastMode", (try? fields.decode(Bool.self,forKey:.value)) == true { tier = "fast" }
                            else { tier = nil }
                        }
                    }
                    let model: String?
                    let options: [Option]?
                }
                let id: String
                let modelSelection: Selection?
            }
            struct Attempt: Decodable { let id, runId: String }
            let thread: Thread
            let providerThreads: [ProviderThread]
            let providerTurns: [Turn]
            let attempts: [Attempt]
            let runs: [Run]
        }
        let projection: Projection
    }

    private let schemaVersion: Int
    private let environmentId, threadId: String
    private let snapshot: Snapshot

    func counts(environment: String, thread: String) -> [CachedTurn] {
        let p = snapshot.projection
        guard schemaVersion == 7, environmentId == environment, threadId == thread,
              p.thread.id == thread, p.thread.deletedAt == nil else { return [] }
        let prefix = "personal/\(environment)/"
        var seen = Set<String>()
        return p.providerTurns.compactMap { turn in
            guard turn.completedAt != nil || turn.startedAt != nil, seen.insert(turn.id).inserted,
                  let source = p.providerThreads.first(where: { $0.id == turn.providerThreadId }),
                  source.ownerNodeId == nil, ["codex","antigravity"].contains(source.driver) else { return nil }
            let usage = turn.turnTokenUsage
            let valid = turn.completedAt != nil && usage?.usageStatus != "unavailable" &&
                (0..<(1 << 45)).contains(usage?.inputTokens ?? -1) &&
                (0..<(1 << 45)).contains(usage?.outputTokens ?? -1)
            // Missing counters are evidence of a gap, never zero-cost usage.
            guard valid || source.driver == "antigravity" else { return nil }
            let run = p.attempts.first { $0.id == turn.runAttemptId }?.runId
            let selection = p.runs.first { $0.id == run }?.modelSelection
            let model = usage?.models?.first ?? turn.model ?? selection?.model ?? ""
            return CachedTurn(thread:prefix + thread, title:valid ? p.thread.title : "", instance:prefix + source.providerInstanceId,
                              driver:source.driver, model:model, tier:selection?.options?.compactMap(\.tier).first ?? "",
                              completed:turn.completedAt, input:valid ? usage?.inputTokens : nil,
                              cached:usage?.cachedInputTokens ?? 0, writes:usage?.cacheCreationTokens ?? 0,
                              output:valid ? usage?.outputTokens : nil, started:turn.startedAt,
                              partial:usage?.usageStatus == "partial")
        }
    }
}

// Keep only the small usage projection in memory across IndexedDB scans.
final class PersonalUsage {
    private var entries = [String:(sequence:Int, turns:[CachedTurn])]()
    private(set) var turns = [CachedTurn]()

    func update(sequences: [String:Int], load: (String) -> [CachedTurn]?) {
        entries = entries.filter { sequences[$0.key] == $0.value.sequence }
        for (key, sequence) in sequences where entries[key] == nil {
            if let result = load(key) { entries[key] = (sequence, result) }
        }
        turns = entries.keys.sorted().flatMap { entries[$0]?.turns ?? [] }
    }
}
