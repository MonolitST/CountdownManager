import CryptoKit
import Darwin
import Foundation
import ZIPFoundation

/// Version 1 uses only stored ZIP members. Data flows in bounded chunks, including movies.
enum ArchiveContainer {
    static let chunk = 512 * 1024
    static let maxDocument = 64 * 1024 * 1024
    private static let maxIndex = 16 * 1024 * 1024
    private static let maxEntries = 100_000

    private static func hex(_ hash: SHA256.Digest) -> String {
        hash.map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    static func hashFile(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: chunk), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return hex(hash.finalize())
    }

    // The ZIP comment covers the entire file before the comment, including the central
    // directory. This catches truncation even if an iterator stops after the last expected member.
    private static let sealLength = 64

    static func seal(_ url: URL) throws {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        guard end >= 22 else { throw ArchiveFailure.invalid }
        try file.seek(toOffset: end - 2)
        guard try file.read(upToCount: 2) == Data([0, 0]) else { throw ArchiveFailure.invalid }
        try file.seek(toOffset: end - 2)
        try file.write(contentsOf: Data([UInt8(sealLength), 0]))
        let sum = try hashFile(url)
        try file.write(contentsOf: Data(sum.utf8))
        try file.synchronize()
    }

    static func checkSeal(_ url: URL, size: Int64) throws {
        guard size >= 22 + sealLength else { throw ArchiveFailure.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var remaining = size - Int64(sealLength)
        var hash = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            let n = Int(min(remaining, Int64(chunk)))
            guard let bytes = try file.read(upToCount: n), bytes.count == n else { throw ArchiveFailure.invalid }
            hash.update(data: bytes)
            remaining -= Int64(n)
        }
        guard try file.read(upToCount: sealLength) == Data(hex(hash.finalize()).utf8) else { throw ArchiveFailure.invalid }
        try file.seek(toOffset: UInt64(size) - UInt64(sealLength + 22))
        guard let end = try file.read(upToCount: 22), end.count == 22,
              end.prefix(4) == Data([80, 75, 5, 6]), end.suffix(2) == Data([UInt8(sealLength), 0]) else {
            throw ArchiveFailure.invalid
        }
    }

    static func write(_ snapshot: ArchiveSnapshot, root: URL, summary: ArchiveSummary,
                      appVersion: String, to url: URL) throws {
        let archive = try Archive(url: url, accessMode: .create)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifest = ArchiveManifest(format: "Countdown Archive", version: 1, created: Date(),
                                       appVersion: appVersion, summary: summary)
        var checksums: [String: String] = [:]
        func add(_ key: String, _ data: Data) throws {
            try archive.addEntry(with: key, type: .file, uncompressedSize: Int64(data.count), bufferSize: chunk) { offset, count in
                try Task.checkCancellation()
                let start = Int(offset)
                return data.subdata(in: start..<(start + count))
            }
            checksums[key] = digest(data)
        }
        try add("manifest.json", encoder.encode(manifest))
        for (key, value) in snapshot.documents.sorted(by: { $0.key < $1.key }) { try add(key, value) }
        func addFile(_ key: String, _ file: URL) throws {
            try Task.checkCancellation()
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            let size = try input.seekToEnd()
            try input.seek(toOffset: 0)
            guard let length = Int64(exactly: size) else { throw ArchiveFailure.unavailable }
            var hash = SHA256()
            try archive.addEntry(with: key, type: .file, uncompressedSize: length, bufferSize: chunk) { _, count in
                try Task.checkCancellation()
                let block = try input.read(upToCount: count) ?? Data()
                guard block.count == count else { throw ArchiveFailure.changed }
                hash.update(data: block)
                return block
            }
            checksums[key] = hex(hash.finalize())
        }
        for attachment in snapshot.attachments {
            let file = try attachment.source(in: root)
            try addFile(attachment.key, file)
            if try attachment.resourceSize(at: file) > 0 {
                try addFile(attachment.resourceKey, attachment.resourceURL(for: file))
            }
        }
        try add("checksums.json", encoder.encode(checksums))
    }

    struct Reader {
        let archive: Archive
        let entries: [String: Entry]
        let checksums: [String: String]
        let snapshot: ArchiveSnapshot
        let preview: ArchivePreview

        init(url: URL, size: Int64, today: Day) throws {
            try checkSeal(url, size: size)
            let zip = try Archive(url: url, accessMode: .read)
            archive = zip
            var index: [String: Entry] = [:]
            var total: Int64 = 0
            for entry in zip {
                try Task.checkCancellation()
                guard entry.type == .file, !entry.isCompressed, entry.compressedSize == entry.uncompressedSize,
                      index.count < maxEntries, entry.path.utf8.count < 128, index[entry.path] == nil,
                      entry.uncompressedSize <= UInt64(size - total) else { throw ArchiveFailure.invalid }
                index[entry.path] = entry
                total += Int64(entry.uncompressedSize)
            }
            entries = index
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let checksumEntry = index["checksums.json"], let manifestEntry = index["manifest.json"] else {
                throw ArchiveFailure.invalid
            }
            let table = try Self.read(zip, checksumEntry, limit: maxIndex)
            let hashes = try decoder.decode([String: String].self, from: table)
            guard Set(hashes.keys) == Set(index.keys).subtracting(["checksums.json"]) else { throw ArchiveFailure.invalid }
            checksums = hashes
            let bytes = try Self.read(zip, manifestEntry, limit: 64 * 1024)
            guard digest(bytes) == hashes["manifest.json"] else { throw ArchiveFailure.invalid }
            let manifest = try decoder.decode(ArchiveManifest.self, from: bytes)
            guard manifest.format == "Countdown Archive" else { throw ArchiveFailure.invalid }
            guard manifest.version == 1 else { throw ArchiveFailure.incompatible }
            guard manifest.appVersion.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil,
                  manifest.appVersion.count <= 40 else { throw ArchiveFailure.invalid }
            var docs: [String: Data] = [:]
            for key in ArchiveSnapshot.paths.keys {
                guard let entry = index[key] else { continue }
                let data = try Self.read(zip, entry, limit: key == ArchiveSnapshot.configuration ? 256 * 1024 : maxDocument)
                guard digest(data) == hashes[key] else { throw ArchiveFailure.invalid }
                docs[key] = data
            }
            let model = try ArchiveSnapshot(documents: docs)
            var expected = Set(docs.keys).union(model.attachments.map(\.key)).union(["manifest.json", "checksums.json"])
            for file in model.attachments {
                if let resource = index[file.resourceKey] {
                    guard resource.uncompressedSize > 0 else { throw ArchiveFailure.invalid }
                    expected.insert(file.resourceKey)
                }
            }
            let payloadSize = total - Int64(bytes.count + table.count)
            guard expected == Set(index.keys), model.summary(bytes: payloadSize) == manifest.summary else {
                throw ArchiveFailure.invalid
            }
            snapshot = model
            preview = ArchivePreview(summary: manifest.summary, created: manifest.created, appVersion: manifest.appVersion,
                                     archiveBytes: size, expired: model.events.items.filter { !$0.isAvailable(on: today) }.count,
                                     identity: digest(table))
        }

        private static func read(_ archive: Archive, _ entry: Entry, limit: Int) throws -> Data {
            guard entry.uncompressedSize <= UInt64(limit) else { throw ArchiveFailure.invalid }
            var buffer = Data()
            let checksum = try archive.extract(entry, bufferSize: chunk) { data in
                try Task.checkCancellation()
                guard data.count <= limit - buffer.count else { throw ArchiveFailure.invalid }
                buffer.append(data)
            }
            guard checksum == entry.checksum, buffer.count == entry.uncompressedSize else { throw ArchiveFailure.invalid }
            return buffer
        }

        func verifyFiles(writingTo root: URL? = nil) throws {
            for attachment in snapshot.attachments {
                let url = try root.map { try attachment.create(in: $0) }
                try verify(attachment.key, output: try url.map { try FileHandle(forWritingTo: $0) })
                if entries[attachment.resourceKey] != nil {
                    let output = try url.map { file in
                        let path = attachment.resourceURL(for: file).path
                        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                        guard fd >= 0 else { throw ArchiveFailure.unavailable }
                        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    }
                    try verify(attachment.resourceKey, output: output)
                }
            }
        }

        private func verify(_ key: String, output: FileHandle?) throws {
            defer { try? output?.close() }
            guard let entry = entries[key] else { throw ArchiveFailure.invalid }
            var count: UInt64 = 0
            var hash = SHA256()
            let checksum = try archive.extract(entry, bufferSize: chunk) { data in
                try Task.checkCancellation()
                count += UInt64(data.count)
                guard count <= entry.uncompressedSize else { throw ArchiveFailure.invalid }
                hash.update(data: data)
                try output?.write(contentsOf: data)
            }
            guard checksum == entry.checksum, count == entry.uncompressedSize,
                  hex(hash.finalize()) == checksums[key] else { throw ArchiveFailure.invalid }
            try output?.synchronize()
        }

        func verifyInstalled(at root: URL) throws {
            for (key, file) in ArchiveSnapshot.paths {
                let url = root.appendingPathComponent(file)
                if let bytes = snapshot.documents[key] {
                    guard try ArchiveContainer.hashFile(url) == digest(bytes) else { throw ArchiveFailure.invalid }
                } else if FileManager.default.fileExists(atPath: url.path) { throw ArchiveFailure.invalid }
            }
            for attachment in snapshot.attachments {
                guard try attachment.matches(in: root, checksums: checksums) else {
                    throw ArchiveFailure.invalid
                }
            }
        }
    }
}
