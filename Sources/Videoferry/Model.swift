import AppKit
import Photos
import SwiftUI

struct VideoItem: Identifiable, Hashable, Sendable {
    let id: String
    let date: Date
    let duration: Double
    let bytes: Int64
    let filename: String
    let isLocal: Bool
    let hasEdit: Bool
    let editExtension: String
    var isFavorite = false
    var albums: [String] = []
    var latitude: Double? = nil
    var longitude: Double? = nil
    var width = 0
    var height = 0

    var monthKey: String { Fmt.monthKey(date) }
    var targetName: String { "\(Fmt.fileStamp(date))_\(filename)" }
    /// Same as targetName with the start of the Photos id added, for the rare clash of name and second.
    var uniqueName: String {
        let tag = String(id.filter { $0.isLetter || $0.isNumber }.prefix(8))
        let ext = (targetName as NSString).pathExtension
        let stem = (targetName as NSString).deletingPathExtension
        return ext.isEmpty ? "\(stem)_\(tag)" : "\(stem)_\(tag).\(ext)"
    }
    func editedName(for name: String) -> String {
        "\((name as NSString).deletingPathExtension)_edited.\(editExtension)"
    }
}

struct MonthGroup: Identifiable, Hashable {
    let id: String
    let date: Date
    var items: [VideoItem]

    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var title: String { Fmt.month.string(from: date) }
    var monthName: String { Fmt.monthOnly.string(from: date) }
    var year: Int { Calendar.current.component(.year, from: date) }
    var cloudOnly: Int { items.filter { !$0.isLocal }.count }
}

/// What the grid shows: a month, or a suggestion such as "Short clips".
struct Shelf: Identifiable, Hashable {
    let id: String
    let title: String
    var note: String? = nil
    var symbol: String? = nil
    let items: [VideoItem]

    var isMonth: Bool { !id.hasPrefix("s:") }
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var cloudOnly: Int { items.filter { !$0.isLocal }.count }
}

struct ReviewSession: Identifiable {
    let id = UUID()
    let title: String
    let items: [VideoItem]
    let start: Int
}

enum Stage: Equatable { case access, loading, browse, destination, transfer, result, confirmDelete, done }

struct Destination: Identifiable, Hashable {
    let id: String
    let name: String
    let folder: URL
    let free: Int64
    let capacity: Int64
    let format: String
    let isVolume: Bool

    var isFAT: Bool { format.localizedCaseInsensitiveContains("FAT") || format.localizedCaseInsensitiveContains("MS-DOS") }
}

struct CopyRecord: Identifiable, Sendable {
    var id: String { item.id }
    let item: VideoItem
    var file: URL
    var sha = ""
    var editedFile: URL?
    var editedSha = ""
    var copied = false
    var verified = false
    var note = ""
    var thumb = ""
}

@MainActor @Observable
final class TransferJob {
    enum Phase { case copying, verifying, finished }
    var phase: Phase = .copying
    var total = 0
    var done = 0
    var verified = 0
    var bytesTotal: Int64 = 0
    var bytesDone: Int64 = 0
    var current = ""
    var paused = false
    var cancelled = false
    var startedAt = Date()
    var records: [CopyRecord] = []
    var deletes: [VideoItem] = []
    var manifest: URL?

    var passed: [CopyRecord] { records.filter(\.verified) }
    var failed: [CopyRecord] { records.filter { !$0.verified } }
    var passedBytes: Int64 { passed.reduce(0) { $0 + $1.item.bytes } }
    var deleteBytes: Int64 { deletes.reduce(0) { $0 + $1.bytes } }
}

@MainActor @Observable
final class AppModel {
    var stage: Stage = .loading
    var mode: AppMode = .photos
    let library = LibraryModel()
    var months: [MonthGroup] = []
    var suggestions: [Shelf] = []
    /// Ids of the videos to move. Ticking a month adds all of its videos; each one can then be left out.
    var picked: Set<String> = []
    /// Ids of the videos to delete without a copy. Never a favourite, never also in `picked`.
    var marked: Set<String> = []
    var focus: String?
    var sortBySize = false
    var review: ReviewSession?
    var volumes: [Destination] = []
    var destination: Destination? { didSet { refreshLibraryState() } }
    var job = TransferJob()
    var accessDenied = false
    var removed = false
    var removeError: String?
    var isDemo = false

    // The library on the drive
    var libraryState: Archive.State = .empty
    /// Whose videos these are: the person this Mac's Photos library belongs to.
    var personName = AppModel.savedPerson
    var otherName = ""
    var newMode: LibraryInfo.Mode = .single
    var legacyOwner = ""
    var libraryError: String?

    // What the last run did
    var movedCount = 0
    var movedBytes: Int64 = 0
    var deletedCount = 0
    var deletedBytes: Int64 = 0

    static var savedPerson: String {
        if let s = UserDefaults.standard.string(forKey: "personName"), !s.isEmpty { return s }
        return NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
    }

    var allItems: [VideoItem] { months.flatMap(\.items) }
    var totalBytes: Int64 { months.reduce(0) { $0 + $1.bytes } }
    var totalCount: Int { months.reduce(0) { $0 + $1.items.count } }
    var maxMonthBytes: Int64 { months.map(\.bytes).max() ?? 1 }
    /// Months with at least one video to move.
    var selectedMonths: [MonthGroup] { months.filter { pickedCount(in: $0) > 0 } }
    var selectedItems: [VideoItem] { allItems.filter { picked.contains($0.id) }.sorted { $0.date < $1.date } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }
    var selectedCount: Int { selectedItems.count }
    var deleteItems: [VideoItem] { allItems.filter { marked.contains($0.id) }.sorted { $0.date < $1.date } }
    var deleteBytes: Int64 { deleteItems.reduce(0) { $0 + $1.bytes } }
    var deleteCount: Int { deleteItems.count }
    var sortedMonths: [MonthGroup] { sortBySize ? months.sorted { $0.bytes > $1.bytes } : months }
    var years: [Int] { Array(Set(months.map(\.year))).sorted(by: >) }

    var focusedShelf: Shelf? {
        if let f = focus, let s = suggestions.first(where: { $0.id == f }) { return s }
        return (months.first { $0.id == focus } ?? months.first).map(shelf(for:))
    }

    func shelf(for month: MonthGroup) -> Shelf { Shelf(id: month.id, title: month.title, items: month.items) }

    /// Space the transfer needs, with a 5 % margin. Edited versions count twice.
    var neededBytes: Int64 {
        let edits = selectedItems.filter(\.hasEdit).reduce(0) { $0 + $1.bytes }
        return Int64(Double(selectedBytes + edits) * 1.05)
    }

    var fitProblem: String? {
        guard let d = destination else { return "Choose where the videos should go." }
        if d.free < neededBytes { return "Not enough space: \(d.name) has \(Fmt.bytes(d.free)) free, this needs \(Fmt.bytes(neededBytes))." }
        if d.isFAT, let big = selectedItems.first(where: { $0.bytes >= 4 * 1_073_741_824 }) {
            return "\(d.name) uses FAT32, which can't hold files over 4 GB like \(big.filename). Use an exFAT or APFS drive."
        }
        return nil
    }

    // MARK: loading

    func start() async {
        guard !isDemo else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited { await load() } else { stage = .access }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if status == .authorized || status == .limited { await load() } else { accessDenied = true }
    }

    func load() async {
        stage = .loading
        let items = await Task.detached(priority: .userInitiated) { LibraryService.shared.loadVideos() }.value
        months = Self.group(items)
        suggestions = Self.suggestions(for: items)
        let ids = Set(items.map(\.id))
        picked = picked.intersection(ids)
        marked = marked.intersection(ids)
        if focus == nil || (!months.contains { $0.id == focus } && !suggestions.contains { $0.id == focus }) { focus = months.first?.id }
        stage = .browse
    }

    static func group(_ items: [VideoItem]) -> [MonthGroup] {
        Dictionary(grouping: items, by: \.monthKey)
            .map { key, list in
                let sorted = list.sorted { $0.date > $1.date }
                return MonthGroup(id: key, date: Fmt.startOfMonth(sorted[0].date), items: sorted)
            }
            .sorted { $0.id > $1.id }
    }

    static func suggestions(for items: [VideoItem]) -> [Shelf] {
        var out: [Shelf] = []
        let short = items.filter { $0.duration > 0 && $0.duration < 3 }.sorted { $0.date > $1.date }
        if !short.isEmpty {
            out.append(Shelf(id: "s:short", title: "Short clips", note: "Under 3 seconds. Often filmed by accident.", symbol: "timer", items: short))
        }
        let dupes = duplicates(in: items)
        if !dupes.isEmpty {
            out.append(Shelf(id: "s:dupes", title: "Possible duplicates",
                             note: "Same length, and the same size or filmed within two minutes. Look before you delete.",
                             symbol: "square.on.square", items: dupes))
        }
        if items.count > 1 {
            out.append(Shelf(id: "s:big", title: "Biggest videos", note: "The 30 videos that take the most space.",
                             symbol: "externaldrive", items: Array(items.sorted { $0.bytes > $1.bytes }.prefix(30))))
        }
        return out
    }

    /// Videos of the same length (to a tenth of a second) that are the same size or were filmed within two minutes.
    static func duplicates(in items: [VideoItem]) -> [VideoItem] {
        let buckets = Dictionary(grouping: items.filter { $0.duration > 0 }) { Int(($0.duration * 10).rounded()) }
        var ids = Set<String>()
        for (_, list) in buckets where list.count > 1 {
            for i in list.indices {
                for j in list.indices where j > i {
                    let a = list[i], b = list[j]
                    if a.bytes == b.bytes || abs(a.date.timeIntervalSince(b.date)) <= 120 { ids.insert(a.id); ids.insert(b.id) }
                }
            }
        }
        return items.filter { ids.contains($0.id) }.sorted { ($0.duration, $0.date) < ($1.duration, $1.date) }
    }

    // MARK: choosing

    enum MonthState { case none, some, all }
    enum Decision { case keep, move, delete }

    /// Videos that can be ticked for moving: everything not marked for deletion.
    func movable(_ items: [VideoItem]) -> [VideoItem] { items.filter { !marked.contains($0.id) } }

    func pickedCount(_ items: [VideoItem]) -> Int { items.reduce(0) { $0 + (picked.contains($1.id) ? 1 : 0) } }
    func pickedCount(in month: MonthGroup) -> Int { pickedCount(month.items) }
    func markedCount(_ items: [VideoItem]) -> Int { items.reduce(0) { $0 + (marked.contains($1.id) ? 1 : 0) } }

    func state(of items: [VideoItem]) -> MonthState {
        let candidates = movable(items)
        let n = pickedCount(candidates)
        return n == 0 ? .none : n == candidates.count ? .all : .some
    }

    func state(of month: MonthGroup) -> MonthState { state(of: month.items) }

    /// All ticked: untick all. Otherwise tick every video not marked for deletion.
    func toggleAll(_ items: [VideoItem]) {
        let ids = movable(items).map(\.id)
        if state(of: items) == .all { picked.subtract(ids) } else { picked.formUnion(ids) }
    }

    func toggleMonth(_ id: String) {
        guard let month = months.first(where: { $0.id == id }) else { return }
        toggleAll(month.items)
    }

    func toggleVideo(_ id: String) { setVideo(id, !picked.contains(id)) }

    func setVideo(_ id: String, _ on: Bool) {
        if on { marked.remove(id); picked.insert(id) } else { picked.remove(id) }
    }

    func decision(_ id: String) -> Decision { marked.contains(id) ? .delete : picked.contains(id) ? .move : .keep }

    /// Favourites can't be deleted without a copy.
    @discardableResult
    func decide(_ item: VideoItem, _ d: Decision) -> Bool {
        switch d {
        case .keep: picked.remove(item.id); marked.remove(item.id)
        case .move: marked.remove(item.id); picked.insert(item.id)
        case .delete:
            guard !item.isFavorite else { return false }
            picked.remove(item.id); marked.insert(item.id)
        }
        return true
    }

    func toggleDelete(_ item: VideoItem) { decide(item, marked.contains(item.id) ? .keep : .delete) }

    func startReview(_ shelf: Shelf, at item: VideoItem? = nil) {
        guard !shelf.items.isEmpty else { return }
        review = ReviewSession(title: shelf.title, items: shelf.items, start: item.flatMap { i in shelf.items.firstIndex(of: i) } ?? 0)
    }

    func continueFromBrowse() {
        if selectedCount > 0 { goToDestination() } else if deleteCount > 0 { stage = .confirmDelete }
    }

    // MARK: drive and library

    func goToDestination() {
        refreshVolumes()
        refreshLibraryState()
        stage = .destination
    }

    func refreshVolumes() {
        guard !isDemo else { return }
        volumes = Volumes.external()
        if let d = destination, d.isVolume, !volumes.contains(where: { $0.id == d.id }) { destination = nil }
        if destination == nil { destination = volumes.first }
    }

    func refreshLibraryState() {
        libraryError = nil
        guard !isDemo else { return }
        guard let d = destination else { libraryState = .empty; return }
        libraryState = Archive.state(of: d.folder)
        if case .library(let info) = libraryState, info.mode == .single, let owner = info.people.first, personName != owner {
            otherName = personName
        }
        if legacyOwner.isEmpty { legacyOwner = personName }
    }

    var trimmedPerson: String { personName.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What the transfer will do to the library on the drive.
    var plan: Archive.Plan {
        switch libraryState {
        case .empty:
            return Archive.Plan(mode: newMode, person: trimmedPerson)
        case .legacy:
            return Archive.Plan(mode: newMode, person: trimmedPerson, existingOwner: newMode == .family ? legacyOwner : nil)
        case .library(let info):
            if info.mode == .single, let owner = info.people.first, owner != trimmedPerson {
                return Archive.Plan(mode: .family, person: trimmedPerson, existingOwner: owner)
            }
            return Archive.Plan(mode: info.mode, person: trimmedPerson)
        }
    }

    var libraryProblem: String? {
        if case .library(let info) = libraryState, info.role == .mirror { return ArchiveError.isMirror.errorDescription }
        if trimmedPerson.isEmpty { return ArchiveError.nameMissing.errorDescription }
        return libraryError
    }

    /// Where a video will land, for example "T7 › videoferry › Sam › 2026 › 2026-08".
    var plannedPath: String {
        guard let d = destination else { return "" }
        let month = selectedItems.last?.monthKey ?? Fmt.monthKey(Date())
        var parts = [d.isVolume ? d.name : d.folder.deletingLastPathComponent().lastPathComponent, d.folder.lastPathComponent]
        if plan.mode == .family { parts.append(Archive.folderName(for: trimmedPerson.isEmpty ? "Name" : trimmedPerson)) }
        parts += [String(month.prefix(4)), month]
        return parts.joined(separator: " › ")
    }

    /// What changes on the drive besides new videos, in one sentence.
    var planNote: String? {
        let p = plan
        switch libraryState {
        case .legacy where p.mode == .family:
            let owner = Archive.folderName(for: p.existingOwner ?? trimmedPerson)
            return "The videos already on the drive move into a folder named \(owner)."
        case .library(let info) where info.mode == .single && p.mode == .family:
            let owner = p.existingOwner ?? ""
            return "This becomes a library for several people. \(owner)'s videos move into a folder named \(Archive.folderName(for: owner))."
        case .library(let info) where info.mode == .family && !info.people.contains(trimmedPerson) && !trimmedPerson.isEmpty:
            return "Adds \(trimmedPerson) to this library."
        default:
            return nil
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder the videos should go to."
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        if panel.runModal() == .OK, let url = panel.url { destination = Volumes.folder(url) }
    }

    // MARK: running

    func startTransfer() {
        guard let dest = destination, !isDemo else { return }
        let items = selectedItems
        let deletes = deleteItems
        let person = trimmedPerson
        let prepared: (info: LibraryInfo, base: URL)
        do {
            prepared = try Archive.prepare(root: dest.folder, plan: plan)
        } catch {
            libraryError = error.localizedDescription
            return
        }
        UserDefaults.standard.set(person, forKey: "personName")
        if !dest.isVolume { LibraryFinder.remember(dest.folder) }
        job = TransferJob()
        job.deletes = deletes
        stage = .transfer
        let job = self.job
        Task {
            await TransferEngine.run(items: items, deletes: deletes, root: dest.folder, base: prepared.base, person: person, job: job)
            self.stage = .result
        }
    }

    /// Removes the checked videos and the ones marked for deletion, with one macOS confirmation.
    func removeVerified() async {
        let moved = job.passed
        let deletes = job.deletes
        let ids = moved.map(\.item.id) + deletes.map(\.id)
        guard !ids.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
            }
            removed = true
            movedCount = moved.count
            movedBytes = moved.reduce(0) { $0 + $1.item.bytes }
            deletedCount = deletes.count
            deletedBytes = deletes.reduce(0) { $0 + $1.bytes }
            stage = .done
        } catch {
            removeError = "Nothing was removed. \(error.localizedDescription)"
        }
    }

    /// Delete-only run: nothing is copied. A log of what went is kept on this Mac.
    func deleteMarked() async {
        let items = deleteItems
        guard !items.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: items.map(\.id), options: nil))
            }
            let logs = URL.applicationSupportDirectory.appendingPathComponent("videoferry/logs", isDirectory: true)
            try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            Manifest.write([], deletes: items, root: logs, person: trimmedPerson,
                           to: logs.appendingPathComponent("videoferry-manifest-\(Fmt.runStamp(Date())).csv"))
            job = TransferJob()
            removed = true
            movedCount = 0
            movedBytes = 0
            deletedCount = items.count
            deletedBytes = items.reduce(0) { $0 + $1.bytes }
            stage = .done
        } catch {
            removeError = "Nothing was deleted. \(error.localizedDescription)"
        }
    }

    /// After a move: the library on the drive, with the new videos in it.
    func openLibrary() {
        mode = .library
        let root = destination?.folder
        Task { await library.refresh(prefer: root) }
    }

    func keepAll() {
        removed = false
        movedCount = 0
        deletedCount = 0
        stage = .done
    }

    func showInFinder() {
        if let url = job.manifest?.deletingLastPathComponent() ?? destination?.folder {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func startOver() {
        picked = []
        marked = []
        removed = false
        removeError = nil
        movedCount = 0
        deletedCount = 0
        job = TransferJob()
        Task { await load() }
    }
}

enum Fmt {
    static let month: DateFormatter = make("MMMM yyyy")
    static let monthOnly: DateFormatter = make("MMMM")
    static let day: DateFormatter = make("d MMMM yyyy, HH:mm")
    static let shortDay: DateFormatter = make("d MMM yyyy")

    private static func make(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    private static let keyFormatter: DateFormatter = posix("yyyy-MM")
    private static let stampFormatter: DateFormatter = posix("yyyy-MM-dd_HHmmss")
    private static let runFormatter: DateFormatter = posix("yyyyMMdd-HHmmss")

    private static func posix(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    static func monthKey(_ d: Date) -> String { keyFormatter.string(from: d) }
    static func fileStamp(_ d: Date) -> String { stampFormatter.string(from: d) }
    static func runStamp(_ d: Date) -> String { runFormatter.string(from: d) }
    static func startOfMonth(_ d: Date) -> Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: d)) ?? d
    }
    static func bytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
    static func duration(_ d: Double) -> String {
        let s = d > 0 ? max(1, Int(d.rounded())) : 0
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func videos(_ n: Int) -> String { n == 1 ? "1 video" : "\(n) videos" }
}
