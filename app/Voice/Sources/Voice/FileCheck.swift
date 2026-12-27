import CryptoKit
import Foundation
import Synchronization

public struct FileCheckError: Error, CustomStringConvertible, Sendable {
    public let why: String
    public var description: String { "His voice files don't match: \(why)" }
}

/// Makes sure the voice folder holds exactly what our own list says, before the voice reads any of it.
public struct FileCheck: Sendable {
    let list: URL     // voice-files.json, with the folder index-files beside it
    let files: URL    // the voice folder
    let record: URL   // fingerprints of the files made on this Mac. The voice must not be able to write it.

    public init(list: URL, files: URL, record: URL) {
        self.list = list
        self.files = files
        self.record = record
    }

    private struct List: Decodable {
        struct Entry: Decodable { var path: String; var bytes: Int; var sha256: String; var from: String }
        var files: [Entry]
    }

    private struct Print: Codable, Equatable, Sendable { var bytes: Int; var sha256: String }

    /// Call before every start. Puts the two index files back, then checks every file.
    public func check() throws {
        let (pinned, made, index) = try read()
        for path in index { try putBack(path, pinned[path]!) }

        var found = try walk()
        var expected = pinned
        let recorded = remembered()
        if let recorded, recorded.keys.contains(where: found.contains) {
            expected.merge(recorded) { first, _ in first }
        } else {
            // Before the first start. What a start that never finished left behind is built again.
            for path in found.intersection(made).sorted() where found.contains(path) {
                // A half-built model goes as a whole folder: an empty one would not be built again.
                var gone = path
                if let end = path.range(of: ".mlmodelc/") {
                    let model = String(path[..<end.upperBound])
                    if !pinned.keys.contains(where: { $0.hasPrefix(model) }) { gone = model }
                }
                try FileManager.default.removeItem(at: files.appending(path: gone))
                found = found.filter { $0 != gone && !($0.hasPrefix(gone) && made.contains($0)) }
            }
        }
        if let extra = found.subtracting(expected.keys).sorted().first { throw FileCheckError(why: "extra file \(extra)") }
        if let gone = Set(expected.keys).subtracting(found).sorted().first { throw FileCheckError(why: "missing file \(gone)") }
        try compare(expected)
    }

    /// Call after a start that worked. The first time, it records the files made on this Mac.
    public func remember() throws {
        let (pinned, made, _) = try read()
        let found = try walk()
        if let recorded = remembered(), recorded.keys.contains(where: found.contains) { return }
        var prints: [String: Print] = [:]
        for path in found.subtracting(pinned.keys) {
            guard made.contains(path) else { throw FileCheckError(why: "unexpected new file \(path)") }
            prints[path] = try fingerprint(path)
        }
        try JSONEncoder().encode(prints).write(to: record, options: .atomic)
    }

    private func read() throws -> (pinned: [String: Print], made: Set<String>, index: [String]) {
        let entries = try JSONDecoder().decode(List.self, from: Data(contentsOf: list)).files
        var pinned: [String: Print] = [:], made = Set<String>(), index: [String] = []
        for e in entries {
            if e.from == "made on this Mac" { made.insert(e.path); continue }
            pinned[e.path] = Print(bytes: e.bytes, sha256: e.sha256)
            if e.from == "index" { index.append(e.path) }
        }
        return (pinned, made, index)
    }

    private func remembered() -> [String: Print]? {
        guard let data = try? Data(contentsOf: record) else { return nil }
        return try? JSONDecoder().decode([String: Print].self, from: data)
    }

    private func putBack(_ path: String, _ print: Print) throws {
        let ours = list.deletingLastPathComponent().appending(path: "index-files")
            .appending(path: (path as NSString).lastPathComponent)
        let data = try Data(contentsOf: ours)
        guard data.count == print.bytes, Self.hex(SHA256.hash(data: data)) == print.sha256 else {
            throw FileCheckError(why: "our own copy of \(path) is wrong")
        }
        let there = files.appending(path: path)
        try FileManager.default.createDirectory(at: there.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Atomic: a link planted in its place is replaced, not followed.
        try data.write(to: there, options: .atomic)
    }

    /// Every file in the voice folder, as a path inside it. Links and other odd things are refused.
    private func walk() throws -> Set<String> {
        guard let walker = FileManager.default.enumerator(atPath: files.path) else {
            throw FileCheckError(why: "the voice folder is not there")
        }
        var found = Set<String>()
        while let path = walker.nextObject() as? String {
            switch walker.fileAttributes?[.type] as? FileAttributeType {
            case .typeDirectory: continue
            case .typeRegular: found.insert(path)
            default: throw FileCheckError(why: "\(path) is not a plain file")
            }
        }
        return found
    }

    private func fingerprint(_ path: String) throws -> Print {
        let data = try Data(contentsOf: files.appending(path: path), options: .alwaysMapped)
        return Print(bytes: data.count, sha256: Self.hex(SHA256.hash(data: data)))
    }

    private func compare(_ expected: [String: Print]) throws {
        let all = Array(expected)
        let bad = Mutex<[String]>([])
        // Side by side, because there are 800 MB to read.
        DispatchQueue.concurrentPerform(iterations: all.count) { i in
            let (path, print) = all[i]
            if (try? fingerprint(path)) != print { bad.withLock { $0.append(path) } }
        }
        if let path = bad.withLock({ $0.sorted().first }) { throw FileCheckError(why: "altered file \(path)") }
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
