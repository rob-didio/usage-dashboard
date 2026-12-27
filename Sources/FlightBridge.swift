import Foundation
import WebKit

// A cold usage-log scan must never delay a project request. Keep the mutable
// Git history cache on its own actor, independent of both usage monitors.
private actor FlightReader {
    let directory: URL
    let reader: InFlight

    init(home: String, repository: String) {
        directory = URL(fileURLWithPath:home).appendingPathComponent(".t3/userdata")
        reader = InFlight(repository:repository,home:home)
    }

    func read() throws -> (String,[String:URL]) {
        let cache = Reviews.read(directory,flightOnly:true)
        let snapshot = reader.read(cache)
        var destinations = [String:URL]()
        for row in snapshot.pulls ?? [] {
            if let key = row["pullKey"] { destinations[key] = cache.links[key] }
        }
        return (String(decoding:try JSONEncoder().encode(snapshot),as:UTF8.self),destinations)
    }
}

@MainActor
final class FlightBridge: NSObject, WKScriptMessageHandlerWithReply {
    private let reader: FlightReader
    private(set) var links = [String:URL]()

    init(home: String = NSHomeDirectory(),
         repository: String = UserDefaults.standard.string(forKey:"flightRepository") ?? "") {
        reader = FlightReader(home:home,repository:repository)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.body as? String == "read" else {
            replyHandler(nil,"Invalid project request")
            return
        }
        Task {
            do {
                let (json,destinations) = try await reader.read()
                links = destinations
                replyHandler(json,nil)
            } catch {
                replyHandler(nil,"Project data unavailable")
            }
        }
    }
}
