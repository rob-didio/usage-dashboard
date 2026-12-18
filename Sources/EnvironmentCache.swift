import Foundation

// T3 desktop persists the latest server-config for each environment in Chromium
// IndexedDB. Never open LevelDB for writing or take a lock on the running app.
// Only consider the selected environment's config and its exact thread key prefix.
struct EnvironmentCache {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/t3code-v2/IndexedDB/t3code_app_0.indexeddb.leveldb")
    private let id: String
    private let key: [UInt8]
    private let threadPrefix: [UInt8]
    private typealias Record = (sequence:Int, value:[UInt8])
    private var threadRecords = [String:Record]()
    private var references = [String:Record]()
    private var includeThreads = false
    private var newest: (sequence: Int, value: [UInt8])?
    private static let store: [UInt8] = [0, 1, 4, 1] // connection-runtime / server-config / data

    init(_ environment: UUID) {
        id = environment.uuidString.lowercased()
        threadPrefix = Array((id + ":").data(using:.utf16BigEndian)!)
        key = Self.store + [1, 36] + Array(id.data(using: .utf16BigEndian)!)
    }

    private struct Snapshot: Decodable {
        struct Config: Decodable {
            struct Environment: Decodable { let environmentId: String }
            let environment: Environment
            let providers: [Entry]
        }
        struct Entry: Decodable {
            let provider: Provider?
            enum Field: String, CodingKey { case driver }
            init(from decoder: Decoder) throws {
                let driver = try decoder.container(keyedBy: Field.self).decode(String.self, forKey: .driver)
                provider = ["codex", "antigravity"].contains(driver) ? try? Provider(from: decoder) : nil
            }
        }
        let environmentId: String
        let config: Config
    }

    func providers(in directory: URL = directory, usage: PersonalUsage? = nil) -> [Provider]? {
        var reader = self
        reader.includeThreads = usage != nil
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])) ?? []
        for file in files where ["log", "ldb"].contains(file.pathExtension) {
            guard let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? 0) <= 64 << 20,
                  let data = try? Data(contentsOf: file) else { continue }
            if file.pathExtension == "log" { try? reader.log(Array(data)) }
            else { try? reader.table(data) }
        }
        guard let value = reader.newest?.value, let providers = try? decode(value) else { return nil }
        if let usage {
            let records = reader.threadRecords.filter { !$0.value.value.isEmpty }
            usage.update(sequences:records.mapValues(\.sequence)) { thread in
                guard let record = records[thread] else { return nil }
                return try? reader.readThread(record, thread:thread, directory:directory)
            }
        }
        return providers
    }

    private func decode(_ value: [UInt8]) throws -> [Provider] {
        var cursor = Bytes(value)
        _ = try cursor.variable() // IndexedDB record version
        let payload = try cursor.take(cursor.left)
        let data = payload.starts(with: [255, 17, 2]) ? Data(try Bytes.inflate(Array(payload.dropFirst(3)))) : Data(payload)
        // Blink/V8 prefixes a serialized string with a version and its length.
        let prefix = "{\"schemaVersion\":1,\"environmentId\":\"\(id)\",\"config\":"
        for encoding: String.Encoding in [.isoLatin1, .utf16LittleEndian] {
            guard let start = data.prefix(64 + 2 * prefix.count).range(of: prefix.data(using: encoding)!)?.lowerBound,
                  start < 64 else { continue }
            guard let string = String(data: data[start...], encoding: encoding) else { throw Invalid.data }
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(string.utf8))
            guard snapshot.environmentId == id, snapshot.config.environment.environmentId == id else { break }
            return snapshot.config.providers.compactMap { $0.provider?.fromPersonalMac(id) }
        }
        throw Invalid.data
    }

    private mutating func accept(_ sequence: Int, _ value: [UInt8]) {
        if sequence > (newest?.sequence ?? -1) { newest = (sequence, value) }
    }

    private mutating func record(_ name: [UInt8], sequence: Int, value: [UInt8]) {
        if name == key { accept(sequence,value); return }
        guard includeThreads, name.starts(with:[0,1,3]), name.count > 6,
              name[3] == 1 || name[3] == 3, name[4] == 1 else { return }
        var bytes = Bytes(name)
        bytes.position = 5
        guard let length = try? bytes.variable(), length <= 2048, length * 2 == bytes.left,
              bytes.left > threadPrefix.count, name[bytes.position...].starts(with:threadPrefix),
              let thread = String(bytes:name[(bytes.position + threadPrefix.count)...],encoding:.utf16BigEndian) else { return }
        if name[3] == 1 {
            if sequence > (threadRecords[thread]?.sequence ?? -1) { threadRecords[thread] = (sequence,value) }
        } else if sequence > (references[thread]?.sequence ?? -1) { references[thread] = (sequence,value) }
    }

    // Large IndexedDB values have a separate Blink wrapper. Only follow a
    // numeric reference with a matching key, wrapper type and exact length.
    private func readThread(_ record: Record, thread: String, directory: URL) throws -> [CachedTurn] {
        var input = Bytes(record.value)
        _ = try input.variable()
        var data = Data(try input.take(input.left))
        if data.starts(with:[255,17,1]) {
            guard let ref = references[thread], ref.sequence >= record.sequence else { throw Invalid.data }
            var marker = Bytes(Array(data.dropFirst(3))), meta = Bytes(ref.value)
            let size = try marker.variable()
            guard size <= 8 << 20, try marker.variable() == 0, try meta.integer(1) == 0 else { throw Invalid.data }
            let number = try meta.variable()
            let type = "application/vnd.blink-idb-value-wrapper"
            guard try meta.variable() == type.count, try meta.take(2 * type.count) == Array(type.data(using:.utf16BigEndian)!),
                  try meta.variable() == size, meta.left == 0 else { throw Invalid.data }
            let folder = String(format:"%02x",(number >> 8) & 255)
            let file = directory.deletingPathExtension().appendingPathExtension("blob")
                .appendingPathComponent("1/\(folder)/" + String(number,radix:16))
            let attrs = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink == false, attrs.fileSize == size else { throw Invalid.data }
            data = try Data(contentsOf:file)
        }
        if data.starts(with:[255,17,2]) { data = Data(try Bytes.inflate(Array(data.dropFirst(3)))) }
        for encoding: String.Encoding in [.isoLatin1,.utf16LittleEndian] {
            let prefix = "{\"schemaVersion\":7,\"environmentId\":\"\(id)\""
            guard let start = data.prefix(256).range(of:prefix.data(using:encoding)!)?.lowerBound, start < 64 else { continue }
            let projection = try JSONDecoder().decode(PersonalProjection.self,from:Data(data[start...]))
            return projection.counts(environment:id,thread:thread)
        }
        return []
    }

    // LevelDB log records can straddle multiple 32 KiB physical blocks.
    private mutating func log(_ data: [UInt8]) throws {
        var input = Bytes(data), batch = [UInt8]()
        while input.left >= 7 {
            let room = 32768 - input.position % 32768
            if room < 7 { try input.skip(room); continue }
            try input.skip(4)
            let count = try input.integer(2), kind = try input.integer(1)
            guard (1...4).contains(kind), count <= room - 7 else { return }
            if kind <= 2 { batch.removeAll(keepingCapacity: true) }
            batch += try input.take(count)
            guard kind == 1 || kind == 4 else { continue }
            var record = Bytes(batch)
            let first = try record.integer(8), total = try record.integer(4)
            guard total <= record.left, first <= Int.max - total else { throw Invalid.data }
            for i in 0..<total {
                let type = try record.integer(1)
                let name = try record.take(record.variable())
                let size = type == 1 ? try record.variable() : 0
                if name == key || (includeThreads && name.starts(with:[0,1,3])) {
                    self.record(name,sequence:first + i,value:try record.take(size))
                } else { try record.skip(size) }
            }
        }
    }

    // Sorted tables have an index of last keys. Include the block immediately
    // following the store as its first records may also belong to the store.
    private mutating func table(_ data: Data) throws {
        guard data.count >= 48, data.suffix(8).elementsEqual([87,251,128,139,36,117,71,219]) else { return }
        func block(_ handle: inout Bytes) throws -> Bytes {
            let start = try handle.variable(), size = try handle.variable()
            guard start < data.count, size < data.count - start else { throw Invalid.data }
            let bytes = Array(data[start..<(start + size)])
            switch data[start + size] {
            case 0: return Bytes(bytes)
            case 1: return Bytes(try Bytes.inflate(bytes))
            default: throw Invalid.data
            }
        }
        var footer = Bytes(Array(data.suffix(48)))
        _ = try footer.variable()
        _ = try footer.variable()
        var index = try block(&footer)
        var previous = false
        try index.rows { lastKey, handle in
            let relevant = lastKey.starts(with: Self.store) || (includeThreads && lastKey.starts(with:[0,1,3]))
            defer { previous = relevant }
            guard previous || relevant else { return }
            var pointer = Bytes(handle), items = try block(&pointer)
            try items.rows { name, value in
                guard name.count > 8, name.starts(with:key) || (includeThreads && name.starts(with:[0,1,3])) else { return }
                var trailer = Bytes(Array(name.suffix(8)))
                let type = try trailer.integer(1)
                record(Array(name.dropLast(8)), sequence:try trailer.integer(7), value:type == 1 ? value : [])
            }
        }
    }
}

private enum Invalid: Error { case data }

private struct Bytes {
    let data: [UInt8]
    var position = 0
    var left: Int { data.count - position }
    init(_ bytes: [UInt8]) { data = bytes }

    mutating func skip(_ size: Int) throws {
        guard size >= 0 && size <= left else { throw Invalid.data }
        position += size
    }
    mutating func take(_ size: Int) throws -> [UInt8] {
        let start = position
        try skip(size)
        return Array(data[start..<position])
    }
    mutating func integer(_ size: Int) throws -> Int {
        guard left >= size else { throw Invalid.data }
        var n = 0
        for i in 0..<size { n |= Int(data[position+i]) << (8*i) }
        guard n >= 0 else { throw Invalid.data }
        position += size
        return n
    }
    mutating func variable() throws -> Int {
        var result = 0
        for i in 0..<9 {
            let b = try integer(1)
            result |= (b & 127) << (7*i)
            if b < 128 { return result }
        }
        throw Invalid.data
    }
    mutating func rows(_ visit: ([UInt8], [UInt8]) throws -> Void) throws {
        guard left >= 4 else { throw Invalid.data }
        var tail = Bytes(Array(data.suffix(4)))
        let end = data.count - 4 - 4 * (try tail.integer(4))
        var key = [UInt8]()
        while position < end {
            let shared = try variable(), extra = try variable(), size = try variable()
            guard shared <= key.count, extra <= 65536 else { throw Invalid.data }
            key = Array(key.prefix(shared)) + (try take(extra))
            try visit(key, take(size))
        }
    }

    // Raw Snappy blocks are used by both Chromium and LevelDB.
    static func inflate(_ bytes: [UInt8]) throws -> [UInt8] {
        var input = Bytes(bytes)
        let size = try input.variable()
        guard size <= 8 << 20 else { throw Invalid.data }
        var output = [UInt8]()
        output.reserveCapacity(size)
        while output.count < size {
            let tag = try input.integer(1), kind = tag & 3, length = tag >> 2
            if kind == 0 {
                let n = length < 60 ? length + 1 : try input.integer(length - 59) + 1
                guard n <= size - output.count else { throw Invalid.data }
                output += try input.take(n)
            } else {
                let n = kind == 1 ? 4 + (length & 7) : length + 1
                let offset = kind == 1 ? try input.integer(1) + ((tag & 224) << 3) : try input.integer(kind == 2 ? 2 : 4)
                guard offset > 0, offset <= output.count, n <= size - output.count else { throw Invalid.data }
                for _ in 0..<n { output.append(output[output.count - offset]) }
            }
        }
        return output
    }
}
