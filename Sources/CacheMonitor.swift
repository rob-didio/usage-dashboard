import Foundation

/// File descriptors follow an inode, so watch each directory as well as its
/// files. T3 replaces JSON atomically and Chromium creates new logs on rotation.
final class CacheMonitor {
    struct Snapshot: Equatable {
        let environment: UUID?
        let data: String
        let localAvailable: Bool
        let remoteAvailable: Bool
        let windows: [UsageWindow]
        let personalTurns: [CachedTurn]
    }

    private final class Watch {
        let source: DispatchSourceFileSystemObject
        let inode: ino_t

        init?(url: URL, queue: DispatchQueue, onChange: @escaping () -> Void) {
            let descriptor = open(url.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { return nil }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { close(descriptor); return nil }
            inode = info.st_ino
            source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
            source.setEventHandler(handler: onChange)
            source.setCancelHandler { close(descriptor) }
            source.resume()
        }

        deinit { source.cancel() }
    }

    // All reads and mutable watcher state are serialized off the UI thread.
    private let queue = DispatchQueue(label: "dashboard.cache", qos: .utility)
    private let local: URL
    private let remote: URL
    private let receive: (Snapshot) -> Void
    private var watches = [URL: Watch]()
    private var pending = Set<URL>()
    private var environment: UUID?
    private var localProviders: [Provider]?
    private var remoteProviders: [Provider]?
    private var personal = PersonalUsage()
    private var last: Snapshot?
    private var timer: DispatchSourceTimer?

    init(local: URL, remote: URL = EnvironmentCache.directory, receive: @escaping (Snapshot) -> Void) {
        self.local = local
        self.remote = remote
        self.receive = receive
    }

    func refresh(environment: UUID?) {
        queue.async { [self] in
            if timer == nil {
                // Recover missed notifications and directories that did not exist at launch.
                let fallback = DispatchSource.makeTimerSource(queue: queue)
                fallback.schedule(deadline: .now() + 15, repeating: 15, leeway: .seconds(1))
                fallback.setEventHandler { [weak self] in self?.scan() }
                fallback.resume()
                timer = fallback
            }
            if self.environment != environment { personal = PersonalUsage() }
            self.environment = environment
            scan(force: true)
        }
    }

    deinit { timer?.cancel() }

    private func changed(_ directory: URL) {
        // Bound the delay even during continuous writes to unrelated IndexedDB records.
        guard pending.insert(directory).inserted else { return }
        queue.asyncAfter(deadline: .now() + (directory == local ? 0.12 : 0.35)) { [weak self] in
            guard let self, self.pending.remove(directory) != nil else { return }
            self.scan(only: directory)
        }
    }

    private func watch(_ directory: URL, extensions: Set<String>) {
        func attach(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_ino != watches[url]?.inode else { return }
            watches[url] = Watch(url: url, queue: queue) { [weak self] in self?.changed(directory) }
        }
        attach(directory)
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let files = Set(entries.filter { extensions.contains($0.pathExtension) })
        for url in watches.keys where url.deletingLastPathComponent().path == directory.path && !files.contains(url) {
            watches[url] = nil
        }
        for url in files { attach(url) }
    }

    private func scan(only directory: URL? = nil, force: Bool = false) {
        if directory == nil || directory == local {
            watch(local, extensions: ["json"])
            localProviders = try? Provider.read(from: local)
        }
        if directory == nil || directory == remote {
            if let environment {
                watch(remote, extensions: ["log", "ldb"])
                remoteProviders = EnvironmentCache(environment).providers(in: remote, usage:personal)
            } else {
                watches = watches.filter { $0.key != remote && $0.key.deletingLastPathComponent().path != remote.path }
                remoteProviders = nil
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode((localProviders ?? []) + (remoteProviders ?? [])) else { return }
        let value = Snapshot(environment: environment, data: String(decoding: bytes, as: UTF8.self),
                             localAvailable: localProviders != nil, remoteAvailable: remoteProviders != nil,
                             windows: UsageWindow.current((localProviders ?? []) + (remoteProviders ?? [])),
                             personalTurns: remoteProviders == nil ? [] : personal.turns)
        guard force || value != last else { return }
        last = value
        receive(value)
    }
}
