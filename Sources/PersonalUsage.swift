import Foundation

// T3 desktop also stores partial thread snapshots for connected environments.
// Decode only identifiers, titles, model selection, timestamps and settled
// usage. Ignore messages, tool results and all other projection fields.
struct CachedTurn: Equatable {
    let thread, title, instance, driver, model, tier, completed: String
    let input, cached, writes, output: Int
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
                }
                let id, providerThreadId: String
                let completedAt, model, runAttemptId: String?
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
            guard let usage = turn.turnTokenUsage, let input = usage.inputTokens, let output = usage.outputTokens,
                  input >= 0, output >= 0, input < 1 << 45, output < 1 << 45,
                  let end = turn.completedAt, seen.insert(turn.id).inserted,
                  let source = p.providerThreads.first(where: { $0.id == turn.providerThreadId }),
                  source.ownerNodeId == nil, ["codex","antigravity"].contains(source.driver) else { return nil }
            let run = p.attempts.first { $0.id == turn.runAttemptId }?.runId
            let selection = p.runs.first { $0.id == run }?.modelSelection
            let model = usage.models?.first ?? turn.model ?? selection?.model ?? ""
            return CachedTurn(thread:prefix + thread, title:p.thread.title, instance:prefix + source.providerInstanceId,
                              driver:source.driver, model:model, tier:selection?.options?.compactMap(\.tier).first ?? "",
                              completed:end, input:input, cached:usage.cachedInputTokens ?? 0,
                              writes:usage.cacheCreationTokens ?? 0, output:output)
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
