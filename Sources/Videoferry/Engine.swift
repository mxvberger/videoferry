import CryptoKit
import Foundation
import Photos

/// Copy, verify, record. Every file is hashed (SHA-256) while it streams out of Photos,
/// then read back from the drive, bypassing the cache, and compared.
enum TransferEngine {
    /// `root` is the library folder (logs, settings); `base` is where this person's timeline starts.
    static func run(items: [VideoItem], deletes: [VideoItem] = [], root: URL, base: URL, person: String, job: TransferJob) async {
        // Keep the Mac awake and out of App Nap while copying; iCloud downloads can take hours.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying videos")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let known = Manifest.knownFiles(in: root)
        var owners = known.mapValues(\.uuid)   // file path -> video that owns it (earlier runs + this run)
        // checked files by content: an identical video already in the library is stored once
        var twins: [String: URL] = [:]
        for (path, k) in known where FileManager.default.fileExists(atPath: path) { twins[k.sha] = twins[k.sha] ?? URL(fileURLWithPath: path) }
        let bytesTotal = items.reduce(0) { $0 + $1.bytes }
        await MainActor.run {
            job.total = items.count
            job.bytesTotal = bytesTotal
            job.startedAt = Date()
            job.phase = .copying
        }

        var records: [CopyRecord] = []
        var offset: Int64 = 0
        for item in items {
            while await MainActor.run(body: { job.paused && !job.cancelled }) {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if await MainActor.run(body: { job.cancelled }) { break }
            await MainActor.run { job.current = item.filename }
            let start = offset
            let target = targetFile(for: item, in: base, owners: owners)
            let record = await copyOne(item, to: target, known: known, twins: twins) { written in
                Task { @MainActor in job.bytesDone = start + written }
            }
            if owners[record.file.path] == nil || record.file == target { owners[record.file.path] = item.id }
            if let e = record.editedFile { owners[e.path] = item.id }
            if record.copied, !record.sha.isEmpty { twins[record.sha] = twins[record.sha] ?? record.file }
            if record.copied, let e = record.editedFile, !record.editedSha.isEmpty { twins[record.editedSha] = twins[record.editedSha] ?? e }
            offset += item.bytes
            records.append(record)
            let snapshot = records
            let doneBytes = offset
            await MainActor.run {
                job.records = snapshot
                job.done = snapshot.count
                job.bytesDone = doneBytes
            }
        }

        let manifest = root.appendingPathComponent("videoferry-manifest-\(Fmt.runStamp(Date())).csv")
        Manifest.write(records, deletes: deletes, root: root, person: person, to: manifest)
        await MainActor.run {
            job.phase = .verifying
            job.verified = 0
            job.manifest = manifest
        }
        var checked = 0
        for i in records.indices {
            if records[i].copied { records[i] = verify(records[i]) }
            checked += 1
            let n = checked
            await MainActor.run { job.verified = n }
        }
        // Still frames for the library, made from the checked copy on the drive.
        for i in records.indices where records[i].verified {
            let source = records[i].editedFile ?? records[i].file
            let sha = records[i].editedFile == nil ? records[i].sha : records[i].editedSha
            let out = Archive.thumbsFolder(root).appendingPathComponent(Thumbs.name(forSha: sha))
            if await Thumbs.make(from: source, to: out) { records[i].thumb = Archive.relative(out, to: root) }
        }
        Manifest.write(records, deletes: deletes, root: root, person: person, to: manifest)
        let final = records
        await MainActor.run {
            job.records = final
            job.phase = .finished
        }
    }

    /// Where a video goes: <folder>/YYYY/YYYY-MM/<date>_<time>_<name>. A file that already belongs to a
    /// different video (same name, same second) is never overwritten: this one gets its id added to the name.
    static func targetFile(for item: VideoItem, in folder: URL, owners: [String: String]) -> URL {
        let monthFolder = folder
            .appendingPathComponent(String(item.monthKey.prefix(4)), isDirectory: true)
            .appendingPathComponent(item.monthKey, isDirectory: true)
        let file = monthFolder.appendingPathComponent(item.targetName)
        if let owner = owners[file.path], owner != item.id {
            return monthFolder.appendingPathComponent(item.uniqueName)
        }
        return file
    }

    /// An identical, already checked file elsewhere in the library (another person's copy of the same video).
    static func twin(of sha: String, size: Int64, besides file: URL, in twins: [String: URL]) -> URL? {
        guard !sha.isEmpty, let t = twins[sha], t.path != file.path, FileStat.size(t) == size else { return nil }
        return t
    }

    static func copyOne(_ item: VideoItem, to file: URL, known: [String: Manifest.KnownFile], twins: [String: URL] = [:],
                        progress: @escaping @Sendable (Int64) -> Void) async -> CopyRecord {
        let monthFolder = file.deletingLastPathComponent()
        var rec = CopyRecord(item: item, file: file)
        do {
            try FileManager.default.createDirectory(at: monthFolder, withIntermediateDirectories: true)
        } catch {
            rec.note = "Can't write to the drive: \(error.localizedDescription)"
            return rec
        }
        guard let asset = LibraryService.shared.asset(item.id) else { rec.note = "No longer in Photos"; return rec }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let original = resources.first(where: { $0.type == .video }) ?? resources.first(where: { $0.type == .fullSizeVideo }) else {
            rec.note = "No video file in Photos"
            return rec
        }

        if let k = known[file.path], k.uuid == item.id, item.bytes > 0, FileStat.size(file) == item.bytes {
            rec.sha = k.sha
            rec.note = "Already on the drive"
        } else {
            do {
                rec.sha = try await ResourceStream.copy(original, to: file, progress: progress)
                rec.note = item.isLocal ? "Copied" : "Downloaded from iCloud"
            } catch {
                rec.note = "Copy failed: \(error.localizedDescription)"
                return rec
            }
            if item.bytes > 0, FileStat.size(file) != item.bytes {
                rec.note = "Size on the drive differs from Photos"
                return rec
            }
            // Reuse another copy only if it still reads back identical; a damaged twin never replaces a good fresh copy.
            if let t = twin(of: rec.sha, size: FileStat.size(file), besides: file, in: twins), (try? Hashing.sha256(of: t)) == rec.sha {
                try? FileManager.default.removeItem(at: file)   // the fresh copy; the library already holds this exact video
                rec.file = t
                rec.note = "Already in the library"
            }
        }
        if rec.file == file {
            try? FileManager.default.setAttributes([.modificationDate: item.date, .creationDate: item.date], ofItemAtPath: file.path)
        }

        if item.hasEdit, let edited = resources.first(where: { $0.type == .fullSizeVideo }) {
            // in this person's own folder, unless the library already holds this exact edited version
            let editedFile = monthFolder.appendingPathComponent(item.editedName(for: file.lastPathComponent))
            rec.editedFile = editedFile
            if let k = known[editedFile.path], k.uuid == item.id, FileStat.size(editedFile) > 0 {
                rec.editedSha = k.sha
            } else {
                do {
                    rec.editedSha = try await ResourceStream.copy(edited, to: editedFile, progress: { _ in })
                    if let t = twin(of: rec.editedSha, size: FileStat.size(editedFile), besides: editedFile, in: twins),
                       (try? Hashing.sha256(of: t)) == rec.editedSha {
                        try? FileManager.default.removeItem(at: editedFile)
                        rec.editedFile = t
                        rec.copied = true
                        return rec
                    }
                } catch {
                    rec.note = "Edited version failed: \(error.localizedDescription)"
                    return rec
                }
            }
            try? FileManager.default.setAttributes([.modificationDate: item.date], ofItemAtPath: editedFile.path)
        }
        rec.copied = true
        return rec
    }

    static func verify(_ record: CopyRecord) -> CopyRecord {
        var r = record
        var problems: [String] = []
        var files = [(r.file, r.sha)]
        if let e = r.editedFile { files.append((e, r.editedSha)) }
        for (url, expected) in files {
            guard FileManager.default.fileExists(atPath: url.path) else { problems.append("\(url.lastPathComponent) is missing"); continue }
            guard let actual = try? Hashing.sha256(of: url) else { problems.append("\(url.lastPathComponent) can't be read"); continue }
            if expected.isEmpty || actual != expected { problems.append("\(url.lastPathComponent) differs from the original") }
        }
        if problems.isEmpty, r.item.bytes > 0, FileStat.size(r.file) != r.item.bytes { problems.append("wrong size") }
        r.verified = problems.isEmpty
        if !problems.isEmpty { r.note = problems.joined(separator: "; ") }
        return r
    }
}

/// Streams one PhotoKit resource (downloading from iCloud if needed) into a file, hashing on the way.
enum ResourceStream {
    private final class Sink: @unchecked Sendable {
        var hasher = SHA256()
        let handle: FileHandle
        var error: Error?
        var written: Int64 = 0
        var lastReport: Int64 = 0
        var request: PHAssetResourceDataRequestID = 0
        init(handle: FileHandle) { self.handle = handle }
    }

    static func copy(_ resource: PHAssetResource, to url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> String {
        let fm = FileManager.default
        let part = url.appendingPathExtension("part")
        try? fm.removeItem(at: part)
        guard fm.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: part)
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        let sink = Sink(handle: handle)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                sink.request = PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { data in
                    guard sink.error == nil else { return }
                    do {
                        try sink.handle.write(contentsOf: data)
                        sink.hasher.update(data: data)
                        sink.written += Int64(data.count)
                        if sink.written - sink.lastReport > 4_000_000 {
                            sink.lastReport = sink.written
                            progress(sink.written)
                        }
                    } catch {
                        sink.error = error
                        PHAssetResourceManager.default().cancelDataRequest(sink.request)
                    }
                }, completionHandler: { error in
                    if let e = sink.error ?? error { cont.resume(throwing: e) } else { cont.resume() }
                })
            }
            if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
            try handle.close()
        } catch {
            try? handle.close()
            try? fm.removeItem(at: part)
            throw error
        }
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: part, to: url)
        return sink.hasher.finalize().hex
    }
}

enum Hashing {
    /// SHA-256 of a file read back from the disk, not from the cache.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().hex
    }
}

enum FileStat {
    static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? -1
    }
}

/// One CSV per run in the library folder. The first 11 columns are the command-line tool's; the rest feed the library:
/// paths relative to the library, whose videos, what Photos knew (favourite, albums, place) and the thumbnail.
enum Manifest {
    static let cliFields = ["uuid", "date", "month", "file", "sha256", "edited_file", "edited_sha256", "bytes", "copied", "verified", "note"]
    static let fields = cliFields + ["path", "edited_path", "person", "action", "name", "duration", "favorite", "albums",
                                     "latitude", "longitude", "width", "height", "thumb"]

    static func isLog(_ name: String) -> Bool { name.hasPrefix("videoferry-manifest-") && name.hasSuffix(".csv") }

    static func logs(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter(isLog).sorted()
    }

    static func columns(_ header: [String]) -> [String: Int] {
        Dictionary(header.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func write(_ records: [CopyRecord], deletes: [VideoItem] = [], root: URL, person: String, to url: URL) {
        let iso = ISO8601DateFormatter()
        func meta(_ i: VideoItem) -> [String] {
            [i.filename, String(format: "%.2f", i.duration), i.isFavorite ? "yes" : "no", i.albums.joined(separator: " | "),
             i.latitude.map { String(format: "%.6f", $0) } ?? "", i.longitude.map { String(format: "%.6f", $0) } ?? "",
             i.width > 0 ? String(i.width) : "", i.height > 0 ? String(i.height) : ""]
        }
        var rows = [fields]
        for r in records {
            rows.append([r.item.id, iso.string(from: r.item.date), r.item.monthKey, r.file.path, r.sha,
                         r.editedFile?.path ?? "", r.editedSha, String(r.item.bytes),
                         r.copied ? "yes" : "no", r.verified ? "yes" : "no", r.note,
                         Archive.relative(r.file, to: root), r.editedFile.map { Archive.relative($0, to: root) } ?? "",
                         person, "move"] + meta(r.item) + [r.thumb])
        }
        for d in deletes {
            rows.append([d.id, iso.string(from: d.date), d.monthKey, "", "", "", "", String(d.bytes), "no", "no", "Deleted without a copy",
                         "", "", person, "delete"] + meta(d) + [""])
        }
        try? writeRows(rows, to: url)
    }

    static func writeRows(_ rows: [[String]], to url: URL) throws {
        let text = rows.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\n") + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    struct KnownFile: Equatable, Sendable { let uuid: String; let sha: String }

    /// file path -> (video, source hash) for files earlier runs verified. Lets a run resume,
    /// and protects those files from being overwritten by a different video.
    /// Paths are resolved against `folder`, so logs from another drive name or the mirror still match.
    static func knownFiles(in folder: URL) -> [String: KnownFile] {
        var known: [String: KnownFile] = [:]
        for name in logs(in: folder) {
            guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else { continue }
            let rows = parse(text)
            guard let header = rows.first else { continue }
            let col = columns(header)
            for row in rows.dropFirst() {
                func v(_ k: String) -> String { col[k].flatMap { $0 < row.count ? row[$0] : nil } ?? "" }
                let ok = v("verified") == "yes"
                for (fk, pk, sk) in [("file", "path", "sha256"), ("edited_file", "edited_path", "edited_sha256")] {
                    guard let url = Archive.resolve(file: v(fk), path: v(pk), root: folder) else { continue }
                    let f = url.path, s = v(sk)
                    if ok, !s.isEmpty {
                        // a second video stored as the same file (identical content) never takes it over
                        if let old = known[f], old.sha == s, old.uuid != v("uuid") { continue }
                        known[f] = KnownFile(uuid: v("uuid"), sha: s)
                    } else if known[f]?.uuid == v("uuid") {
                        known.removeValue(forKey: f)
                    }
                }
            }
        }
        return known
    }

    private static func escape(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    /// RFC 4180 CSV. Works on unicode scalars: Swift treats "\r\n" as one Character,
    /// and the command-line tool writes \r\n line endings.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var quoted = false
        var chars = Array(text.unicodeScalars)
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" {
                quoted = true
            } else if c == "," {
                row.append(String(field)); field = .init()
            } else if c == "\n" {
                row.append(String(field)); field = .init()
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else if c != "\r" {
                field.append(c)
            }
            i += 1
        }
        return rows
    }
}

extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
