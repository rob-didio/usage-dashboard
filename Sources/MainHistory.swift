import Foundation
import CryptoKit
import zlib

// Only read local files, including every intermediate directory. Never run Git,
// load repository configuration, follow alternates or ask for missing objects.
enum LocalFile {
    static func openFile(_ path: String, privateOnly: Bool = false) -> FileHandle? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor:fd, closeOnDealloc:true)
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              !privateOnly || (info.st_mode & 0o7777 == 0o600 && info.st_nlink == 1) else { return nil }
        return file
    }

    static func bytes(_ path: String, limit: Int, privateOnly: Bool = false) -> Data? {
        guard let file = openFile(path,privateOnly:privateOnly),
              let data = try? file.read(upToCount:limit+1), data.count <= limit else { return nil }
        return data
    }

    static func names(_ path: String, limit: Int) -> [String]? {
        let fd = open(path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return errno == ENOENT ? [] : nil }
        guard let dir = fdopendir(fd) else { close(fd); return nil }
        defer { closedir(dir) }
        var names = [String]()
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to:&entry.pointee.d_name) {
                $0.withMemoryRebound(to:CChar.self, capacity:Int(MAXPATHLEN)) { String(cString:$0) }
            }
            if name == "." || name == ".." { continue }
            guard names.count < limit else { return nil }
            names.append(name)
        }
        return names
    }
}

extension String {
    func matches(_ pattern: String) -> Bool {
        range(of:"\\A(?:\(pattern))\\z",options:.regularExpression) != nil
    }
    var isSHA: Bool { matches("[0-9a-f]{40}") }
}

final class MainHistory {
    struct Revision: Encodable {
        let sha: String
        let time: Int
        let number: Int?
        let merge: Bool
    }

    private var history = [Revision]()
    private var lastRoot = ""
    private var packs = [(String,Data)]()
    private var packedRef: (path:String, inode:ino_t, modified:timespec, sha:String)?

    private func tip(_ git: String) -> String? {
        if let data = LocalFile.bytes(git+"/refs/heads/main",limit:64) {
            let sha = String(decoding:data,as:UTF8.self).trimmingCharacters(in:.newlines)
            return sha.isSHA ? sha : nil
        }
        let path = git+"/packed-refs"
        var info = stat()
        guard let file = LocalFile.openFile(path), fstat(file.fileDescriptor,&info) == 0 else { return nil }
        if let old = packedRef, old.path == path, old.inode == info.st_ino,
           old.modified.tv_sec == info.st_mtimespec.tv_sec, old.modified.tv_nsec == info.st_mtimespec.tv_nsec {
            return old.sha
        }
        guard info.st_size <= 16_777_216, let data = try? file.read(upToCount:16_777_216),
              let line = data.split(separator:10).first(where:{ $0.suffix(16).elementsEqual(" refs/heads/main".utf8) }),
              line.count == 56 else { return nil }
        let sha = String(decoding:line.prefix(40),as:UTF8.self)
        guard sha.isSHA else { return nil }
        packedRef = (path,info.st_ino,info.st_mtimespec,sha)
        return sha
    }

    // Version 2 pack index, binary search by object ID. Fail closed on unsupported
    // offsets, reference deltas or missing history rather than skipping a revision.
    private func offset(_ index: Data, _ id: Data) -> UInt64? {
        func word(_ i: Int) -> Int {
            index[i..<i+4].reduce(0) { $0 << 8 | Int($1) }
        }
        guard index.count >= 1032, word(0) == 0xff744f63, word(4) == 2 else { return nil }
        let count = word(1028)
        guard 1032 + count*28 + 40 <= index.count else { return nil }
        var low = 0, high = count
        while low < high {
            let mid = (low+high)/2, start = 1032 + mid*20
            let key = index[start..<start+20]
            if key == id {
                let value = word(1032 + count*24 + mid*4)
                return value < 0x80000000 ? UInt64(value) : nil
            }
            if key.lexicographicallyPrecedes(id) { low = mid+1 } else { high = mid }
        }
        return nil
    }

    private func inflateObject(_ data: Data) -> Data? {
        var buffer = [UInt8](repeating:0,count:131072)
        var length = UInt(buffer.count)
        let status = data.withUnsafeBytes { bytes in
            uncompress(&buffer,&length,bytes.bindMemory(to:UInt8.self).baseAddress,UInt(bytes.count))
        }
        return status == Z_OK ? Data(buffer.prefix(Int(length))) : nil
    }

    // Offset deltas refer backwards within this pack. Bound chain depth, input
    // and output independently, then verify the reconstructed commit below.
    private func packed(_ file: FileHandle, at position: UInt64, depth: Int = 0) -> Data? {
        guard depth <= 12, position >= 12, (try? file.seek(toOffset:position)) != nil,
              let bytes = try? file.read(upToCount:131072), let first = bytes.first,
              let end = bytes.prefix(10).firstIndex(where:{ $0 < 128 }) else { return nil }
        var payload = bytes.dropFirst(end+1)
        if first & 0x70 == 0x10 { return inflateObject(payload) }
        guard first & 0x70 == 0x60, var byte = payload.popFirst() else { return nil }
        var distance = UInt64(byte & 127)
        while byte >= 128 {
            guard distance < 1 << 54, let next = payload.popFirst() else { return nil }
            byte = next
            distance = ((distance+1) << 7) | UInt64(byte & 127)
        }
        guard distance > 0, distance < position, var delta = inflateObject(payload),
              let base = packed(file,at:position-distance,depth:depth+1) else { return nil }
        func size() -> Int? {
            var result = 0
            for shift in [0,7,14] {
                guard let b = delta.popFirst() else { return nil }
                result |= Int(b & 127) << shift
                if b < 128 { return result }
            }
            return nil
        }
        guard size() == base.count, let total = size(), total <= 131072 else { return nil }
        var output = Data()
        while let op = delta.popFirst() {
            if op < 128 {
                guard op > 0, delta.count >= Int(op) else { return nil }
                output.append(delta.prefix(Int(op)))
                delta = delta.dropFirst(Int(op))
            } else {
                var start = 0, count = 0
                for bit in 0..<7 where op & (1 << bit) != 0 {
                    guard let b = delta.popFirst() else { return nil }
                    if bit < 4 { start |= Int(b) << (8*bit) }
                    else { count |= Int(b) << (8*(bit-4)) }
                }
                if count == 0 { count = 65536 }
                guard start+count <= base.count else { return nil }
                output.append(base[start..<start+count])
            }
            guard output.count <= total else { return nil }
        }
        return output.count == total ? output : nil
    }

    private func commit(_ objects: String, sha: String) -> Data? {
        let id = Data(stride(from:0,to:40,by:2).map { UInt8(sha.dropFirst($0).prefix(2),radix:16)! })
        // Verify Git's object identifier before trusting any parent or PR number.
        if let raw = LocalFile.bytes(objects+"/\(sha.prefix(2))/\(sha.dropFirst(2))",limit:131072),
           let data = inflateObject(raw), let end = data.firstIndex(of:0),
           data.prefix(end).elementsEqual("commit \(data.count-end-1)".utf8),
           Data(Insecure.SHA1.hash(data:data)) == id { return data.dropFirst(end+1) }
        for (path,index) in packs {
            guard let position = offset(index,id), let file = LocalFile.openFile(path),
                  let data = packed(file,at:position),
                  Data(Insecure.SHA1.hash(data:Data("commit \(data.count)\0".utf8)+data)) == id else { continue }
            return data
        }
        return nil
    }

    func read(_ root: String) -> [Revision] {
        let git = root+"/.git", objects = git+"/objects"
        guard var sha = tip(git) else { return [] }
        if root == lastRoot, history.first?.sha == sha { return history }
        lastRoot = root
        history = []
        defer { packs = [] }
        var remaining = 32*1024*1024
        for name in LocalFile.names(objects+"/pack",limit:256) ?? [] where name.matches("pack-[0-9a-f]{40}[.]idx") {
            let path = objects+"/pack/"+name
            if let index = LocalFile.bytes(path,limit:remaining) {
                remaining -= index.count
                packs.append((String(path.dropLast(3))+"pack",index))
            }
        }
        for _ in 0..<64 {
            guard let bytes = commit(objects,sha:sha), let text = String(data:bytes,encoding:.utf8),
                  let boundary = text.range(of:"\n\n") else { break }
            let header = text[..<boundary.lowerBound].split(separator:"\n")
            let parents = header.filter { $0.hasPrefix("parent ") }
            guard let stamp = header.first(where:{ $0.hasPrefix("committer ") })?.split(separator:" ").dropLast().last,
                  let time = Int(stamp), time > 0, time <= Int(Date().timeIntervalSince1970)+60 else { break }
            let subject = text[boundary.upperBound...].prefix(while:{ $0 != "\n" })
            let merge = parents.count > 1
            let match = merge ? subject.firstMatch(of: #/^Merge pull request #(\d+) /#)?.1 :
                subject.firstMatch(of: #/ \(#(\d+)\)$/#)?.1
            history.append(Revision(sha:sha,time:time,number:match.flatMap { Int($0) },merge:merge))
            guard let first = parents.first else { break }
            sha = String(first.dropFirst(7))
            if !sha.isSHA { break }
        }
        return history
    }
}
