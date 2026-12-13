import AppKit
import AVFoundation
import Foundation

/// Settings of a library on a drive, kept in <root>/.videoferry/library.json.
struct LibraryInfo: Codable, Hashable, Sendable {
    enum Mode: String, Codable, Sendable { case single, family }
    enum Role: String, Codable, Sendable { case main, mirror }

    var id = UUID().uuidString
    var version = 1
    var mode: Mode
    var people: [String]
    var created = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))   // whole seconds, as stored
    var role: Role = .main
    var mirroredAt: Date? = nil
    var mirrorName: String? = nil
    var mirroredCount: Int? = nil
    var favorites: [String: Bool] = [:]

    init(mode: Mode, people: [String]) {
        self.mode = mode
        self.people = people
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .single
        people = try c.decodeIfPresent([String].self, forKey: .people) ?? []
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        role = try c.decodeIfPresent(Role.self, forKey: .role) ?? .main
        mirroredAt = try c.decodeIfPresent(Date.self, forKey: .mirroredAt)
        mirrorName = try c.decodeIfPresent(String.self, forKey: .mirrorName)
        mirroredCount = try c.decodeIfPresent(Int.self, forKey: .mirroredCount)
        favorites = try c.decodeIfPresent([String: Bool].self, forKey: .favorites) ?? [:]
    }
}

enum ArchiveError: LocalizedError {
    case isMirror, nameMissing

    var errorDescription: String? {
        switch self {
        case .isMirror: "This drive is the mirror of your library. Choose the main drive; the mirror is updated from there."
        case .nameMissing: "Type whose videos these are."
        }
    }
}

/// The library on the drive. Videos stay plain files in plain folders:
/// one person:      <root>/YYYY/YYYY-MM/<file>
/// several people:  <root>/<person>/YYYY/YYYY-MM/<file>
/// Settings and thumbnails live in <root>/.videoferry, the logs (CSV) in <root>.
enum Archive {
    enum State: Equatable { case empty, legacy, library(LibraryInfo) }

    /// What a transfer does to the library: create it, add a person, or turn it into a library for several people.
    struct Plan: Equatable {
        var mode: LibraryInfo.Mode
        var person: String
        /// Whose videos are already on the drive, when a one-person library becomes one for several people.
        var existingOwner: String? = nil
    }

    private static var fm: FileManager { .default }

    static func hidden(_ root: URL) -> URL { root.appendingPathComponent(".videoferry", isDirectory: true) }
    static func infoURL(_ root: URL) -> URL { hidden(root).appendingPathComponent("library.json") }
    static func thumbsFolder(_ root: URL) -> URL { hidden(root).appendingPathComponent("thumbs", isDirectory: true) }

    static func read(_ root: URL) -> LibraryInfo? {
        guard let data = try? Data(contentsOf: infoURL(root)) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(LibraryInfo.self, from: data)
    }

    static func write(_ info: LibraryInfo, to root: URL) throws {
        try fm.createDirectory(at: hidden(root), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(info).write(to: infoURL(root), options: .atomic)
    }

    static func state(of root: URL) -> State {
        if let info = read(root) { return .library(info) }
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        if names.contains(where: { isYearFolder($0) || Manifest.isLog($0) }) { return .legacy }
        return .empty
    }

    static func isYearFolder(_ name: String) -> Bool { name.count == 4 && name.allSatisfy(\.isASCII) && name.allSatisfy(\.isNumber) }

    /// A person's name as a folder name: no slashes or colons, no leading dot, never a bare year.
    static func folderName(for person: String) -> String {
        var s = person.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        while s.hasPrefix(".") { s.removeFirst() }
        if s.count > 60 { s = String(s.prefix(60)).trimmingCharacters(in: .whitespaces) }
        if s.isEmpty { s = "Videos" }
        if isYearFolder(s) { s += " videos" }
        return s
    }

    /// The folder a person's timeline starts in.
    static func base(root: URL, info: LibraryInfo, person: String) -> URL {
        info.mode == .family ? root.appendingPathComponent(folderName(for: person), isDirectory: true) : root
    }

    @discardableResult
    static func prepare(root: URL, plan: Plan) throws -> (info: LibraryInfo, base: URL) {
        let person = plan.person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !person.isEmpty else { throw ArchiveError.nameMissing }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var info: LibraryInfo
        switch state(of: root) {
        case .empty:
            info = LibraryInfo(mode: plan.mode, people: [person])
        case .legacy:
            if plan.mode == .single {
                info = LibraryInfo(mode: .single, people: [person])
            } else {
                let owner = clean(plan.existingOwner) ?? person
                try moveTimeline(in: root, into: folderName(for: owner))
                info = LibraryInfo(mode: .family, people: unique([owner, person]))
            }
        case .library(let existing):
            info = existing
            if info.role == .mirror { throw ArchiveError.isMirror }
            switch info.mode {
            case .single:
                if let owner = info.people.first, owner != person, plan.mode == .family {
                    try moveTimeline(in: root, into: folderName(for: owner))
                    info.mode = .family
                    info.people = unique([owner, person])
                } else if info.people.isEmpty {
                    info.people = [person]
                }
            case .family:
                if !info.people.contains(person) { info.people.append(person) }
            }
        }
        try write(info, to: root)
        return (info, base(root: root, info: info, person: person))
    }

    /// Moves a one-person timeline (<root>/YYYY/…) into <root>/<folder>/YYYY/… and updates every log to match.
    static func moveTimeline(in root: URL, into folder: String) throws {
        let target = root.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let years = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter(isYearFolder).sorted()
        for year in years {
            try merge(root.appendingPathComponent(year, isDirectory: true), into: target.appendingPathComponent(year, isDirectory: true))
        }
        try rewriteLogs(in: root) { parts in
            guard parts.person == nil else { return nil }
            return ([folder] + parts.timeline).joined(separator: "/")
        }
    }

    /// Moves a folder's contents into another one. Never overwrites: on a clash the old file stays where it was.
    static func merge(_ src: URL, into dst: URL) throws {
        if !fm.fileExists(atPath: dst.path) {
            try fm.moveItem(at: src, to: dst)
            return
        }
        for name in try fm.contentsOfDirectory(atPath: src.path) {
            let s = src.appendingPathComponent(name), d = dst.appendingPathComponent(name)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: s.path, isDirectory: &isDir)
            if isDir.boolValue { try merge(s, into: d) } else if !fm.fileExists(atPath: d.path) { try fm.moveItem(at: s, to: d) }
        }
        if (try? fm.contentsOfDirectory(atPath: src.path))?.isEmpty == true { try? fm.removeItem(at: src) }
    }

    /// Rewrites the file columns of every log in the library. `move` gets the stored location and returns the new
    /// path relative to the root, or nil to leave the row alone.
    static func rewriteLogs(in root: URL, _ move: (Location) -> String?) throws {
        for name in Manifest.logs(in: root) {
            let url = root.appendingPathComponent(name)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            var rows = Manifest.parse(text)
            guard let header = rows.first else { continue }
            let col = Manifest.columns(header)
            var changed = false
            for i in rows.indices.dropFirst() {
                for (fileKey, pathKey) in [("file", "path"), ("edited_file", "edited_path")] {
                    guard let c = col[fileKey], c < rows[i].count, !rows[i][c].isEmpty else { continue }
                    let stored = col[pathKey].flatMap { $0 < rows[i].count ? rows[i][$0] : nil } ?? ""
                    guard let loc = location(file: rows[i][c], path: stored), let new = move(loc) else { continue }
                    rows[i][c] = root.appendingPathComponent(new).path
                    if let p = col[pathKey], p < rows[i].count { rows[i][p] = new }
                    changed = true
                }
            }
            if changed { try Manifest.writeRows(rows, to: url) }
        }
    }

    /// A stored file split at its year folder: person folder (if any) and "YYYY/YYYY-MM/name".
    struct Location: Equatable {
        var person: String?
        var timeline: [String]
    }

    static func location(file: String, path: String) -> Location? {
        if !path.isEmpty {
            let comps = path.split(separator: "/").map(String.init)
            guard let i = yearIndex(comps) else { return nil }
            return Location(person: i > 0 ? comps[i - 1] : nil, timeline: Array(comps[i...]))
        }
        let comps = file.split(separator: "/").map(String.init)
        guard let i = yearIndex(comps) else { return nil }
        return Location(person: nil, timeline: Array(comps[i...]))
    }

    /// Index of the last "YYYY/YYYY-MM" pair, with at least a file name after it.
    static func yearIndex(_ comps: [String]) -> Int? {
        guard comps.count >= 3 else { return nil }
        for i in stride(from: comps.count - 3, through: 0, by: -1) {
            let y = comps[i], m = comps[i + 1]
            if isYearFolder(y), m.count == 7, m.hasPrefix(y + "-") { return i }
        }
        return nil
    }

    /// Where a logged file is now. Logs written under another drive name, on another Mac or on the mirror still resolve.
    static func resolve(file: String, path: String, root: URL) -> URL? {
        if !path.isEmpty { return root.appendingPathComponent(path) }
        guard !file.isEmpty else { return nil }
        if file.hasPrefix(root.path + "/") { return URL(fileURLWithPath: file) }
        let comps = file.split(separator: "/").map(String.init)
        guard let i = yearIndex(comps) else { return URL(fileURLWithPath: file) }
        if i > 0 {
            let withPerson = root.appendingPathComponent(comps[(i - 1)...].joined(separator: "/"))
            if fm.fileExists(atPath: withPerson.path) { return withPerson }
        }
        let plain = root.appendingPathComponent(comps[i...].joined(separator: "/"))
        if fm.fileExists(atPath: plain.path) { return plain }
        return URL(fileURLWithPath: file)
    }

    static func relative(_ url: URL, to root: URL) -> String {
        let p = url.path, r = root.path + "/"
        return p.hasPrefix(r) ? String(p.dropFirst(r.count)) : ""
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}

/// Small still frames of each video, saved next to the library so it can be browsed without the drive.
enum Thumbs {
    static func name(forSha sha: String) -> String { "\(sha.prefix(24)).jpg" }

    @discardableResult
    static func make(from video: URL, to out: URL, side: CGFloat = 480) async -> Bool {
        if FileManager.default.fileExists(atPath: out.path) { return true }
        let asset = AVURLAsset(url: video)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side, height: side)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let time = CMTime(seconds: min(1.0, max(0, duration.isFinite ? duration / 2 : 0)), preferredTimescale: 600)
        guard let cg = try? await generator.image(at: time).image else { return false }
        guard let data = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return false }
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: out, options: .atomic)) != nil
    }
}
