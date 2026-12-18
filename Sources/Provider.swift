import Foundation
import CryptoKit

// Decode only the status fields needed by the dashboard. T3 also caches tools,
// model capabilities and other metadata which should never go into the view.
struct Provider: Decodable, Encodable {
    struct Window: Codable {
        let id: String
        let label: String
        let usedPercent: Double
        let resetsAt: String?
        let windowDurationMins: Int?
    }
    struct Limits: Codable {
        struct Credits: Codable { let availableCount: Int }
        struct Unavailable: Codable { let reason: String }
        let unavailable: Unavailable?
        let checkedAt: String
        let windows: [Window]
        let resetCredits: Credits?
    }
    private struct Auth: Decodable {
        let status: String?
        let label: String?
        let email: String?
        let workspaceId: String?
    }
    private(set) var remote = false
    private(set) var instanceId: String
    let driver: String
    let displayName: String
    let plan: String?
    let identity: String?
    let state: String
    let usageLimits: Limits?

    private enum Fields: String, CodingKey {
        case instanceId, driver, displayName, enabled, auth, usageLimits
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Fields.self)
        instanceId = try fields.decode(String.self, forKey: .instanceId)
        driver = try fields.decode(String.self, forKey: .driver)
        displayName = try fields.decodeIfPresent(String.self, forKey: .displayName) ?? instanceId
        let auth = try fields.decodeIfPresent(Auth.self, forKey: .auth)
        plan = auth?.label
        let parts = [auth?.email?.lowercased(), auth?.workspaceId]
        if parts.contains(where: { $0?.isEmpty == false }) {
            let key = ([driver] + parts.map { $0 ?? "" }).joined(separator: "\0")
            identity = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        } else {
            identity = nil
        }
        if try fields.decodeIfPresent(Bool.self, forKey: .enabled) == false {
            state = "Disabled in T3"
        } else if let status = auth?.status, status != "authenticated" {
            state = "Sign in through T3"
        } else {
            state = "ready"
        }
        usageLimits = try fields.decodeIfPresent(Limits.self, forKey: .usageLimits)
    }

    func fromPersonalMac(_ environment: String) -> Provider {
        var copy = self
        copy.instanceId = "personal/\(environment)/\(instanceId)"
        copy.remote = true
        return copy
    }

    static func read(from directory: URL) throws -> [Provider] {
        let files = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
        var providers = [Provider]()
        for file in files where file.pathExtension == "json" {
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false,
                  let data = try? Data(contentsOf: file),
                  let provider = try? JSONDecoder().decode(Provider.self, from: data),
                  ["codex", "antigravity", "claudeAgent"].contains(provider.driver) else { continue }
            providers.append(provider)
        }
        return providers.sorted { $0.instanceId < $1.instanceId }
    }
}
