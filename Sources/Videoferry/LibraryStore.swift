import AppKit
import CoreLocation
import Foundation
import Photos

/// One video in the library on the drive, read from the logs.
struct StoredVideo: Identifiable, Hashable, Codable, Sendable {
    var id: String { path }
    var path: String                // the original, relative to the library folder
    var editedPath: String?
    var uuid: String
    var people: [String]
    var date: Date
    var duration: Double
    var bytes: Int64
    var sha: String
    var editedSha: String?
    var name: String
    var favorite: Bool
    var albums: [String]
    var latitude: Double?
    var longitude: Double?
    var thumb: String

    var monthKey: String { Fmt.monthKey(date) }
    /// What plays: the edited version when there is one, as Photos showed it.
    var playPath: String { editedPath ?? path }
    var thumbName: String { Thumbs.name(forSha: editedSha ?? sha) }
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude, latitude != 0 || longitude != 0 else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// A library found on a connected drive, in a chosen folder, or only in this Mac's cache (drive not connected).
struct LibrarySource: Identifiable, Hashable {
    let id: String
    let name: String
    var root: URL?
    var info: LibraryInfo?

    var connected: Bool { root != nil }
    var isMirror: Bool { info?.role == .mirror }
}

enum Catalog {
    /// Every checked video the logs know about, merged per file: the same file logged twice (or stored once for two
    /// people) is one item. Files that no longer exist on the drive are left out.
    static func read(root: URL, info: LibraryInfo?, checkFiles: Bool = true) -> [StoredVideo] {
        var byPath: [String: StoredVideo] = [:]
        let iso = ISO8601DateFormatter()
        let isoFraction = ISO8601DateFormatter()
        isoFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for name in Manifest.logs(in: root) {
            guard let text = try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) else { continue }
            let rows = Manifest.parse(text)
            guard let header = rows.first else { continue }
            let col = Manifest.columns(header)
            for row in rows.dropFirst() {
                func v(_ k: String) -> String { col[k].flatMap { $0 < row.count ? row[$0] : nil } ?? "" }
                guard v("verified") == "yes", v("action") != "delete",
                      let url = Archive.resolve(file: v("file"), path: v("path"), root: root) else { continue }
                let rel = Archive.relative(url, to: root)
                guard !rel.isEmpty else { continue }
                let editedRel = Archive.resolve(file: v("edited_file"), path: v("edited_path"), root: root)
                    .map { Archive.relative($0, to: root) }.flatMap { $0.isEmpty ? nil : $0 }
                var people: [String] = []
                if !v("person").isEmpty { people = [v("person")] }
                else if info?.mode == .family, let first = rel.split(separator: "/").first { people = [String(first)] }
                else if let owner = info?.people.first { people = [owner] }
                let date = iso.date(from: v("date")) ?? isoFraction.date(from: v("date")) ?? Date(timeIntervalSince1970: 0)
                let item = StoredVideo(
                    path: rel, editedPath: editedRel, uuid: v("uuid"), people: people, date: date,
                    duration: Double(v("duration")) ?? 0, bytes: Int64(v("bytes")) ?? 0, sha: v("sha256"),
                    editedSha: v("edited_sha256").isEmpty ? nil : v("edited_sha256"),
                    name: v("name").isEmpty ? (rel as NSString).lastPathComponent : v("name"),
                    favorite: v("favorite") == "yes",
                    albums: v("albums").split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                    latitude: Double(v("latitude")), longitude: Double(v("longitude")), thumb: v("thumb"))
                if var old = byPath[rel] {
                    for p in item.people where !old.people.contains(p) { old.people.append(p) }
                    for a in item.albums where !old.albums.contains(a) { old.albums.append(a) }
                    old.favorite = old.favorite || item.favorite
                    if old.thumb.isEmpty { old.thumb = item.thumb }
                    if old.editedPath == nil { old.editedPath = item.editedPath; old.editedSha = item.editedSha }
                    if old.latitude == nil { old.latitude = item.latitude; old.longitude = item.longitude }
                    if old.duration == 0 { old.duration = item.duration }
                    byPath[rel] = old
                } else {
                    byPath[rel] = item
                }
            }
        }
        var items = Array(byPath.values)
        if checkFiles { items = items.filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0.path).path) } }
        let overrides = info?.favorites ?? [:]
        for i in items.indices { if let f = overrides[items[i].path] { items[i].favorite = f } }
        return items.sorted { $0.date > $1.date }
    }
}

/// This Mac's copy of each library's index and thumbnails, so the library can be browsed with the drive unplugged.
enum CatalogCache {
    struct Saved: Codable {
        var id: String
        var name: String
        var info: LibraryInfo?
        var items: [StoredVideo]
        var savedAt: Date
    }

    static var base: URL { URL.applicationSupportDirectory.appendingPathComponent("videoferry/libraries", isDirectory: true) }
    static func folder(_ id: String) -> URL { base.appendingPathComponent(safe(id), isDirectory: true) }
    static func thumbs(_ id: String) -> URL { folder(id).appendingPathComponent("thumbs", isDirectory: true) }

    static func save(_ s: Saved) {
        try? FileManager.default.createDirectory(at: folder(s.id), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try? e.encode(s).write(to: folder(s.id).appendingPathComponent("catalog.json"), options: .atomic)
    }

    static func all() -> [Saved] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return names.compactMap { name in
            guard let data = try? Data(contentsOf: base.appendingPathComponent(name).appendingPathComponent("catalog.json")) else { return nil }
            return try? d.decode(Saved.self, from: data)
        }
    }

    private static func safe(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}

enum LibraryFinder {
    /// Folders chosen by hand (not a drive's videoferry folder), remembered so they show up again.
    static var customRoots: [URL] {
        (UserDefaults.standard.stringArray(forKey: "libraryFolders") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func remember(_ root: URL) {
        var list = UserDefaults.standard.stringArray(forKey: "libraryFolders") ?? []
        if !list.contains(root.path) { list.append(root.path) }
        UserDefaults.standard.set(list, forKey: "libraryFolders")
    }

    static func connected(_ root: URL, name: String) -> LibrarySource? {
        switch Archive.state(of: root) {
        case .library(let info): return LibrarySource(id: info.id, name: name, root: root, info: info)
        case .legacy: return LibrarySource(id: "legacy-" + root.path, name: name, root: root, info: nil)
        case .empty: return nil
        }
    }

    /// Connected libraries first (a main drive wins over its mirror), then libraries known only from the cache.
    static func discover() -> [LibrarySource] {
        var found: [String: LibrarySource] = [:]
        var roots = Volumes.external().map { ($0.folder, $0.name) }
        roots += customRoots.filter { FileManager.default.fileExists(atPath: $0.path) }.map { ($0, $0.lastPathComponent) }
        for (root, name) in roots {
            guard let s = connected(root, name: name) else { continue }
            if let old = found[s.id], !old.isMirror, s.isMirror { continue }
            found[s.id] = s
        }
        var out = found.values.sorted { $0.name < $1.name }
        for cached in CatalogCache.all() where found[cached.id] == nil {
            out.append(LibrarySource(id: cached.id, name: cached.name, root: nil, info: cached.info))
        }
        return out
    }
}

/// Thumbnails: from this Mac's cache, else from the drive (copied to the cache), else made from the video.
actor ThumbStore {
    static let shared = ThumbStore()
    private var memory: [String: NSImage] = [:]

    func image(for item: StoredVideo, libraryID: String, root: URL?) async -> NSImage? {
        let key = libraryID + "/" + item.thumbName
        if let m = memory[key] { return m }
        let cached = CatalogCache.thumbs(libraryID).appendingPathComponent(item.thumbName)
        let fm = FileManager.default
        if !fm.fileExists(atPath: cached.path), let root {
            let onDrive = item.thumb.isEmpty ? Archive.thumbsFolder(root).appendingPathComponent(item.thumbName) : root.appendingPathComponent(item.thumb)
            if !fm.fileExists(atPath: onDrive.path) {
                // older runs made no thumbnail: make one now, on the drive if it takes it, else only here
                if !(await Thumbs.make(from: root.appendingPathComponent(item.playPath), to: onDrive)) {
                    await Thumbs.make(from: root.appendingPathComponent(item.playPath), to: cached)
                }
            }
            if fm.fileExists(atPath: onDrive.path) {
                try? fm.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: onDrive, to: cached)
            }
        }
        guard let image = NSImage(contentsOf: cached) else { return nil }
        memory[key] = image
        return image
    }
}

/// Reads every video back and compares it with the fingerprint taken when it was copied.
@MainActor @Observable
final class DriveCheck {
    var total = 0
    var done = 0
    var problems: [(name: String, issue: String)] = []
    var running = false
    var finishedAt: Date?
    var cancelled = false

    func run(items: [StoredVideo], root: URL) async {
        total = items.count
        done = 0
        problems = []
        running = true
        cancelled = false
        finishedAt = nil
        for item in items {
            if cancelled { break }
            var files = [(item.path, item.sha)]
            if let e = item.editedPath, let s = item.editedSha { files.append((e, s)) }
            for (rel, sha) in files {
                let url = root.appendingPathComponent(rel)
                let issue: String? = await Task.detached(priority: .utility) {
                    guard FileManager.default.fileExists(atPath: url.path) else { return "missing" }
                    guard let actual = try? Hashing.sha256(of: url) else { return "can't be read" }
                    return sha.isEmpty || actual == sha ? nil : "damaged: differs from the original"
                }.value
                if let issue { problems.append(((rel as NSString).lastPathComponent, issue)) }
            }
            done += 1
        }
        running = false
        finishedAt = Date()
    }
}

/// Copies the library to a second drive and checks every copied video. Only what's missing is copied.
@MainActor @Observable
final class MirrorJob {
    var total = 0
    var done = 0
    var copied = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var problems: [(name: String, issue: String)] = []
    var running = false
    var finishedAt: Date?
    var target = ""
    var cancelled = false

    /// Why a folder can't take the mirror, or nil if it can.
    nonisolated static func refusal(target: URL, libraryID: String) -> String? {
        switch Archive.state(of: target) {
        case .empty: return nil
        case .legacy: return "It already holds videos from another videoferry library."
        case .library(let other): return other.id == libraryID ? nil : "It already holds another videoferry library."
        }
    }

    func run(items: [StoredVideo], from root: URL, to target: URL, targetName: String, info: LibraryInfo?) async {
        self.target = targetName
        total = items.count
        done = 0
        copied = 0
        bytesDone = 0
        bytesTotal = items.reduce(0) { $0 + $1.bytes }
        problems = []
        running = true
        cancelled = false
        finishedAt = nil
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Mirroring videos")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let fm = FileManager.default
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        for item in items {
            if cancelled { break }
            var files = [(item.path, item.sha)]
            if let e = item.editedPath, let s = item.editedSha { files.append((e, s)) }
            for (rel, sha) in files {
                let src = root.appendingPathComponent(rel), dst = target.appendingPathComponent(rel)
                if FileStat.size(dst) == FileStat.size(src), FileStat.size(src) > 0 { continue }   // already mirrored
                let issue: String? = await Task.detached(priority: .userInitiated) {
                    do {
                        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let part = dst.appendingPathExtension("part")
                        try? fm.removeItem(at: part)
                        try fm.copyItem(at: src, to: part)
                        guard (try? Hashing.sha256(of: part)) == sha else {
                            try? fm.removeItem(at: part)
                            return "the copy differs from the original"
                        }
                        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                        try fm.moveItem(at: part, to: dst)
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }.value
                if let issue { problems.append(((rel as NSString).lastPathComponent, issue)) } else if rel == item.path { copied += 1 }
            }
            done += 1
            bytesDone += item.bytes
        }
        // Logs and thumbnails, then the mirror's own settings.
        for name in Manifest.logs(in: root) {
            let d = target.appendingPathComponent(name)
            try? fm.removeItem(at: d)
            try? fm.copyItem(at: root.appendingPathComponent(name), to: d)
        }
        let thumbs = Archive.thumbsFolder(root)
        try? fm.createDirectory(at: Archive.thumbsFolder(target), withIntermediateDirectories: true)
        for name in (try? fm.contentsOfDirectory(atPath: thumbs.path)) ?? [] where !fm.fileExists(atPath: Archive.thumbsFolder(target).appendingPathComponent(name).path) {
            try? fm.copyItem(at: thumbs.appendingPathComponent(name), to: Archive.thumbsFolder(target).appendingPathComponent(name))
        }
        if var mirrorInfo = info {
            mirrorInfo.role = .mirror
            try? Archive.write(mirrorInfo, to: target)
            if problems.isEmpty && !cancelled, var main = Archive.read(root) {
                main.mirroredAt = Date()
                main.mirrorName = targetName
                main.mirroredCount = items.count
                try? Archive.write(main, to: root)
            }
        }
        running = false
        finishedAt = Date()
    }
}

enum PutBack {
    /// Adds a video from the drive back to Photos, with its date, place, favourite and albums. The drive keeps its copy.
    static func run(_ item: StoredVideo, root: URL) async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != .authorized && status != .limited {
            let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard s == .authorized || s == .limited else { throw CocoaError(.userCancelled) }
        }
        let file = root.appendingPathComponent(item.playPath)
        var existing: [String: PHAssetCollection] = [:]
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { c, _, _ in
            if let t = c.localizedTitle, existing[t] == nil { existing[t] = c }
        }
        let albums = item.albums
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            options.originalFilename = item.name
            request.addResource(with: .video, fileURL: file, options: options)
            request.creationDate = item.date
            if let c = item.coordinate { request.location = CLLocation(latitude: c.latitude, longitude: c.longitude) }
            request.isFavorite = item.favorite
            guard let placeholder = request.placeholderForCreatedAsset else { return }
            for title in albums {
                if let album = existing[title] {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                } else {
                    PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title).addAssets([placeholder] as NSArray)
                }
            }
        }
    }
}

/// What the library window shows.
@MainActor @Observable
final class LibraryModel {
    enum Section: Hashable { case all, favorites, places, person(String), album(String), month(String), check, mirror }

    var sources: [LibrarySource] = []
    var source: LibrarySource?
    var items: [StoredVideo] = []
    var loading = false
    var loaded = false
    var selection: Section? = .all
    var search = ""
    var playback: LibraryPlayback?
    var check = DriveCheck()
    var mirror = MirrorJob()
    var notice: String?
    var isDemo = false
    var drives: [Destination] = []

    var connected: Bool { source?.connected == true }
    var libraryID: String { source?.id ?? "" }
    var people: [String] {
        var seen: [String] = []
        for i in items { for p in i.people where !seen.contains(p) { seen.append(p) } }
        return seen.sorted()
    }
    var albums: [(name: String, count: Int)] {
        Dictionary(grouping: items.flatMap(\.albums), by: { $0 }).map { ($0.key, $0.value.count) }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
    var months: [(key: String, title: String, count: Int)] {
        Dictionary(grouping: items, by: \.monthKey).map { key, list in (key, Fmt.month.string(from: Fmt.startOfMonth(list[0].date)), list.count) }
            .sorted { $0.key > $1.key }
    }
    var years: [String] { Array(Set(months.map { String($0.key.prefix(4)) })).sorted(by: >) }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    var title: String {
        switch selection ?? .all {
        case .all: "All videos"
        case .favorites: "Favourites"
        case .places: "Places"
        case .person(let p): p
        case .album(let a): a
        case .month(let k): months.first { $0.key == k }?.title ?? k
        case .check: "Check drive"
        case .mirror: "Mirror"
        }
    }

    var visible: [StoredVideo] {
        var list: [StoredVideo]
        switch selection ?? .all {
        case .all, .check, .mirror: list = items
        case .favorites: list = items.filter(\.favorite)
        case .places: list = items.filter { $0.coordinate != nil }
        case .person(let p): list = items.filter { $0.people.contains(p) }
        case .album(let a): list = items.filter { $0.albums.contains(a) }
        case .month(let k): list = items.filter { $0.monthKey == k }
        }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter { i in
            i.name.lowercased().contains(q) || i.albums.contains { $0.lowercased().contains(q) } || i.people.contains { $0.lowercased().contains(q) }
                || Fmt.month.string(from: i.date).lowercased().contains(q) || Fmt.day.string(from: i.date).lowercased().contains(q)
        }
    }

    /// The visible videos in month sections, newest first.
    var sections: [(key: String, title: String, items: [StoredVideo])] {
        Dictionary(grouping: visible, by: \.monthKey).map { key, list in (key, Fmt.month.string(from: Fmt.startOfMonth(list[0].date)), list) }
            .sorted { $0.key > $1.key }
    }

    func refresh(prefer root: URL? = nil) async {
        guard !isDemo else { return }
        loading = true
        sources = await Task.detached { LibraryFinder.discover() }.value
        let pick = sources.first { root != nil && $0.root?.standardizedFileURL == root?.standardizedFileURL }
            ?? sources.first { $0.id == source?.id && $0.connected }
            ?? sources.first { $0.connected && !$0.isMirror }
            ?? sources.first { $0.id == source?.id }
            ?? sources.first
        if let pick { await open(pick) } else { source = nil; items = []; loading = false }
        loaded = true
    }

    func open(_ s: LibrarySource) async {
        loading = true
        source = s
        if let root = s.root {
            let info = s.info
            items = await Task.detached(priority: .userInitiated) { Catalog.read(root: root, info: info) }.value
            CatalogCache.save(.init(id: s.id, name: s.name, info: s.info, items: items, savedAt: Date()))
        } else {
            items = CatalogCache.all().first { $0.id == s.id }?.items ?? []
        }
        if case .person(let p) = selection ?? .all, !people.contains(p) { selection = .all }
        loading = false
    }

    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open"
        panel.message = "Choose the videoferry folder on your drive."
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if LibraryFinder.connected(url, name: url.lastPathComponent) == nil {
            notice = "No videoferry library in \(url.lastPathComponent)."
            return
        }
        LibraryFinder.remember(url)
        Task { await refresh(prefer: url) }
    }

    func play(_ item: StoredVideo, in list: [StoredVideo]) {
        playback = LibraryPlayback(items: list, start: list.firstIndex(of: item) ?? 0)
    }

    func url(for item: StoredVideo) -> URL? { source?.root?.appendingPathComponent(item.playPath) }

    func toggleFavorite(_ item: StoredVideo) {
        guard let root = source?.root, var info = Archive.read(root) else { return }
        let value = !item.favorite
        info.favorites[item.path] = value
        guard (try? Archive.write(info, to: root)) != nil else { notice = "The drive can't be written to."; return }
        source?.info = info
        for i in items.indices where items[i].path == item.path { items[i].favorite = value }
        CatalogCache.save(.init(id: libraryID, name: source?.name ?? "", info: info, items: items, savedAt: Date()))
    }

    func showInFinder(_ item: StoredVideo) {
        if let u = url(for: item) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    func putBack(_ item: StoredVideo) async {
        guard let root = source?.root else { return }
        do {
            try await PutBack.run(item, root: root)
            notice = "\(item.name) is back in Photos."
        } catch {
            notice = "Couldn't put it back: \(error.localizedDescription)"
        }
    }

    func runCheck() {
        guard let root = source?.root else { return }
        let list = items
        Task { await check.run(items: list, root: root) }
    }

    func refreshDrives() {
        guard !isDemo else { return }
        drives = Volumes.external().filter { $0.folder.standardizedFileURL != source?.root?.standardizedFileURL }
    }

    func runMirror(to drive: Destination) {
        guard let root = source?.root else { return }
        if let why = MirrorJob.refusal(target: drive.folder, libraryID: libraryID) {
            notice = "\(drive.name) can't be the mirror. \(why)"
            return
        }
        let list = items, info = source?.info ?? Archive.read(root)
        Task {
            await mirror.run(items: list, from: root, to: drive.folder, targetName: drive.name, info: info)
            if let s = source { await open(LibraryFinder.connected(root, name: s.name) ?? s) }
        }
    }
}

struct LibraryPlayback: Identifiable {
    let id = UUID()
    let items: [StoredVideo]
    let start: Int
}
