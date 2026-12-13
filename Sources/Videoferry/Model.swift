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

enum Stage: Equatable { case access, loading, browse, destination, transfer, result, done }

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
    var manifest: URL?

    var passed: [CopyRecord] { records.filter(\.verified) }
    var failed: [CopyRecord] { records.filter { !$0.verified } }
    var passedBytes: Int64 { passed.reduce(0) { $0 + $1.item.bytes } }
}

@MainActor @Observable
final class AppModel {
    var stage: Stage = .loading
    var months: [MonthGroup] = []
    /// Ids of the videos to move. Ticking a month adds all of its videos; each one can then be left out.
    var picked: Set<String> = []
    var focus: String?
    var sortBySize = false
    var preview: VideoItem?
    var volumes: [Destination] = []
    var destination: Destination?
    var job = TransferJob()
    var accessDenied = false
    var removed = false
    var removeError: String?
    var isDemo = false

    var totalBytes: Int64 { months.reduce(0) { $0 + $1.bytes } }
    var totalCount: Int { months.reduce(0) { $0 + $1.items.count } }
    var maxMonthBytes: Int64 { months.map(\.bytes).max() ?? 1 }
    /// Months with at least one picked video.
    var selectedMonths: [MonthGroup] { months.filter { pickedCount(in: $0) > 0 } }
    var selectedItems: [VideoItem] { months.flatMap(\.items).filter { picked.contains($0.id) }.sorted { $0.date < $1.date } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }
    var selectedCount: Int { selectedItems.count }
    var focusedMonth: MonthGroup? { months.first { $0.id == focus } ?? months.first }
    var sortedMonths: [MonthGroup] { sortBySize ? months.sorted { $0.bytes > $1.bytes } : months }
    var years: [Int] { Array(Set(months.map(\.year))).sorted(by: >) }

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
        let ids = Set(months.flatMap(\.items).map(\.id))
        picked = picked.intersection(ids)
        if focus == nil || !months.contains(where: { $0.id == focus }) { focus = months.first?.id }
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

    enum MonthState { case none, some, all }

    func pickedCount(in month: MonthGroup) -> Int { month.items.reduce(0) { $0 + (picked.contains($1.id) ? 1 : 0) } }

    func state(of month: MonthGroup) -> MonthState {
        let n = pickedCount(in: month)
        return n == 0 ? .none : n == month.items.count ? .all : .some
    }

    /// A fully ticked month empties; an empty or partly ticked month fills.
    func toggleMonth(_ id: String) {
        guard let month = months.first(where: { $0.id == id }) else { return }
        let ids = month.items.map(\.id)
        if state(of: month) == .all { picked.subtract(ids) } else { picked.formUnion(ids) }
    }

    func toggleVideo(_ id: String) { setVideo(id, !picked.contains(id)) }

    func setVideo(_ id: String, _ on: Bool) {
        if on { picked.insert(id) } else { picked.remove(id) }
    }

    func goToDestination() {
        refreshVolumes()
        stage = .destination
    }

    func refreshVolumes() {
        guard !isDemo else { return }
        volumes = Volumes.external()
        if let d = destination, d.isVolume, !volumes.contains(where: { $0.id == d.id }) { destination = nil }
        if destination == nil { destination = volumes.first }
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

    func startTransfer() {
        guard let dest = destination else { return }
        let items = selectedItems
        job = TransferJob()
        stage = .transfer
        let job = self.job
        Task {
            await TransferEngine.run(items: items, dest: dest, job: job)
            self.stage = .result
        }
    }

    func removeVerified() async {
        let ids = job.passed.map(\.item.id)
        guard !ids.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
            }
            removed = true
            stage = .done
        } catch {
            removeError = "Nothing was removed. \(error.localizedDescription)"
        }
    }

    func keepAll() {
        removed = false
        stage = .done
    }

    func showInFinder() {
        if let url = job.manifest?.deletingLastPathComponent() ?? destination?.folder {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func startOver() {
        picked = []
        removed = false
        removeError = nil
        job = TransferJob()
        Task { await load() }
    }
}

enum Fmt {
    static let month: DateFormatter = make("MMMM yyyy")
    static let monthOnly: DateFormatter = make("MMMM")
    static let day: DateFormatter = make("d MMMM yyyy, HH:mm")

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
        let s = Int(d.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func videos(_ n: Int) -> String { n == 1 ? "1 video" : "\(n) videos" }
}
