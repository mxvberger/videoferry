import CryptoKit
import XCTest
@testable import Videoferry

final class EngineTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vf-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func video(_ id: String = "AAAA1111-2222/L0/001", name: String = "IMG_0001.MOV", date: String = "2026-08-14T18:30:12Z",
               bytes: Int64 = 10, edit: Bool = false, local: Bool = true) -> VideoItem {
        VideoItem(id: id, date: ISO8601DateFormatter().date(from: date)!, duration: 12, bytes: bytes, filename: name,
                  isLocal: local, hasEdit: edit, editExtension: "mov")
    }

    func write(_ text: String, _ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func sha(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).hex }

    // MARK: manifest

    func testManifestRoundTripKeepsAwkwardNames() throws {
        let item = video(name: "Ski, \"Lech\" 2026\nday 2.MOV")
        var rec = CopyRecord(item: item, file: dir.appendingPathComponent("a, \"b\".mov"))
        rec.sha = "abc"; rec.copied = true; rec.verified = true; rec.note = "Copied, then checked"
        let url = dir.appendingPathComponent("videoferry-manifest-1.csv")
        Manifest.write([rec], root: dir, person: "Sam", to: url)
        let rows = Manifest.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0], Manifest.fields)
        XCTAssertEqual(Array(rows[0].prefix(11)), Manifest.cliFields, "the command-line tool's columns come first, unchanged")
        XCTAssertEqual(rows[1][0], item.id)
        XCTAssertEqual(rows[1][3], rec.file.path)
        XCTAssertEqual(rows[1][4], "abc")
        XCTAssertEqual(rows[1][10], "Copied, then checked")
        let col = Manifest.columns(rows[0])
        XCTAssertEqual(rows[1][col["path"]!], "a, \"b\".mov", "path relative to the library")
        XCTAssertEqual(rows[1][col["person"]!], "Sam")
        XCTAssertEqual(rows[1][col["action"]!], "move")
        XCTAssertEqual(rows[1][col["name"]!], item.filename)
    }

    func testKnownFilesLaterRunWinsForSameVideo() throws {
        let f = dir.appendingPathComponent("x.mov").path
        let h = Manifest.fields.joined(separator: ",")
        _ = try write("\(h)\nA,,,\(f),hashA,,,10,yes,yes,Copied\n", "videoferry-manifest-20260101-000000.csv")
        XCTAssertEqual(Manifest.knownFiles(in: dir)[f], .init(uuid: "A", sha: "hashA"))
        // A later failed run of the same video forgets the file...
        _ = try write("\(h)\nA,,,\(f),hashA,,,10,yes,no,differs\n", "videoferry-manifest-20260102-000000.csv")
        XCTAssertNil(Manifest.knownFiles(in: dir)[f])
    }

    func testFailedRowOfOtherVideoKeepsProtection() throws {
        let f = dir.appendingPathComponent("x.mov").path
        let h = Manifest.fields.joined(separator: ",")
        _ = try write("\(h)\nB,,,\(f),hashB,,,10,yes,yes,Copied\n", "videoferry-manifest-20260101-000000.csv")
        _ = try write("\(h)\nA,,,\(f),hashA,,,10,yes,no,differs\n", "videoferry-manifest-20260102-000000.csv")
        XCTAssertEqual(Manifest.knownFiles(in: dir)[f], .init(uuid: "B", sha: "hashB"))
    }

    func testReadsManifestFromCommandLineTool() throws {
        let f = dir.appendingPathComponent("2024/2024-05/x.mov").path
        _ = try write("uuid,date,month,file,sha256,edited_file,edited_sha256,bytes,copied,verified,note\r\nU1,2024-05-01T10:00:00,2024-05,\(f),h1,,,5,yes,yes,copied\r\n",
                      "videoferry-manifest-20240501-100000.csv")
        XCTAssertEqual(Manifest.knownFiles(in: dir)[f], .init(uuid: "U1", sha: "h1"))
    }

    // MARK: file names

    func testFileLayoutByYearAndMonth() {
        let item = video()
        let url = TransferEngine.targetFile(for: item, in: dir, owners: [:])
        let parts = url.pathComponents.suffix(3)
        XCTAssertEqual(Array(parts.prefix(2)), [String(item.monthKey.prefix(4)), item.monthKey])
        XCTAssertEqual(url.lastPathComponent, item.targetName)
        XCTAssertTrue(item.targetName.hasSuffix("_IMG_0001.MOV"))
    }

    func testSameNameSameSecondNeverOverwritesAnotherVideo() {
        let a = video("AAAA1111-2222/L0/001"), b = video("BBBB3333-4444/L0/001")
        let first = TransferEngine.targetFile(for: a, in: dir, owners: [:])
        let second = TransferEngine.targetFile(for: b, in: dir, owners: [first.path: a.id])
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(second.lastPathComponent, b.targetName.replacingOccurrences(of: ".MOV", with: "_BBBB3333.MOV"))
        // Its own file is reused on a resumed run.
        XCTAssertEqual(TransferEngine.targetFile(for: a, in: dir, owners: [first.path: a.id]), first)
    }

    func testEditedNameFollowsChosenName() {
        let item = video(edit: true)
        XCTAssertEqual(item.editedName(for: "2026-08-14_183012_IMG_0001_BBBB3333.MOV"), "2026-08-14_183012_IMG_0001_BBBB3333_edited.mov")
    }

    // MARK: verifier

    func testVerifierPassesIntactCopy() throws {
        let file = try write("hello video", "a.mov")
        var rec = CopyRecord(item: video(bytes: 11), file: file)
        rec.sha = sha("hello video"); rec.copied = true
        XCTAssertTrue(TransferEngine.verify(rec).verified)
    }

    func testVerifierCatchesChangedByte() throws {
        let file = try write("hello videO", "a.mov")
        var rec = CopyRecord(item: video(bytes: 11), file: file)
        rec.sha = sha("hello video"); rec.copied = true
        let r = TransferEngine.verify(rec)
        XCTAssertFalse(r.verified)
        XCTAssertTrue(r.note.contains("differs"))
    }

    func testVerifierCatchesMissingFileAndMissingEdit() throws {
        var rec = CopyRecord(item: video(bytes: 11), file: dir.appendingPathComponent("gone.mov"))
        rec.sha = sha("x"); rec.copied = true
        XCTAssertFalse(TransferEngine.verify(rec).verified)

        let file = try write("hello video", "b.mov")
        rec = CopyRecord(item: video(bytes: 11, edit: true), file: file)
        rec.sha = sha("hello video"); rec.copied = true
        rec.editedFile = dir.appendingPathComponent("b_edited.mov"); rec.editedSha = sha("edit")
        XCTAssertFalse(TransferEngine.verify(rec).verified)
    }

    func testVerifierRejectsEmptyHashAndWrongSize() throws {
        let file = try write("hello video", "c.mov")
        var rec = CopyRecord(item: video(bytes: 11), file: file)
        rec.copied = true
        XCTAssertFalse(TransferEngine.verify(rec).verified, "no recorded hash must never pass")
        rec = CopyRecord(item: video(bytes: 99), file: file)
        rec.sha = sha("hello video"); rec.copied = true
        XCTAssertFalse(TransferEngine.verify(rec).verified)
    }

    func testHashingReadsWholeLargeFile() throws {
        let data = Data((0..<(20 << 20)).map { UInt8($0 % 251) })   // 20 MB, crosses the 8 MB read size
        let url = dir.appendingPathComponent("big.bin")
        try data.write(to: url)
        XCTAssertEqual(try Hashing.sha256(of: url), SHA256.hash(data: data).hex)
    }

    // MARK: model

    @MainActor func testFitChecksSpaceAndFAT32() {
        let m = AppModel()
        let big = video("A", bytes: 5 * 1_073_741_824, edit: true)
        m.months = AppModel.group([big, video("B", date: "2025-01-02T10:00:00Z", bytes: 1000)])
        m.toggleMonth(big.monthKey)
        XCTAssertEqual(m.neededBytes, Int64(Double(10 * 1_073_741_824) * 1.05), "edited versions count twice")
        m.destination = Destination(id: "d", name: "Stick", folder: dir, free: 1 << 40, capacity: 1 << 40, format: "MS-DOS (FAT32)", isVolume: true)
        XCTAssertNotNil(m.fitProblem?.range(of: "FAT32"))
        m.destination = Destination(id: "d", name: "T7", folder: dir, free: 1 << 30, capacity: 1 << 40, format: "ExFAT", isVolume: true)
        XCTAssertNotNil(m.fitProblem?.range(of: "Not enough space"))
        m.destination = Destination(id: "d", name: "T7", folder: dir, free: 1 << 40, capacity: 1 << 40, format: "APFS", isVolume: true)
        XCTAssertNil(m.fitProblem)
    }

    @MainActor func testGroupingSortsMonthsNewestFirstAndSelectionCountsWholeMonths() {
        let items = [video("1", date: "2024-12-31T10:00:00Z"), video("2", date: "2025-01-15T10:00:00Z"),
                     video("3", date: "2025-01-20T10:00:00Z", bytes: 30)]
        let months = AppModel.group(items)
        XCTAssertEqual(months.map(\.id), months.map(\.id).sorted(by: >))
        XCTAssertEqual(months.map { $0.items.count }.reduce(0, +), 3)
        let m = AppModel()
        m.months = months
        m.toggleMonth(items[2].monthKey)
        XCTAssertEqual(m.selectedBytes, months.first { $0.id == items[2].monthKey }!.bytes)
        XCTAssertEqual(m.selectedItems.map(\.date), m.selectedItems.map(\.date).sorted(), "copies run oldest first")
    }

    @MainActor func testSingleVideosCanBeLeftOutOrAddedAlone() {
        let jan = [video("a", date: "2025-01-10T10:00:00Z", bytes: 10), video("b", date: "2025-01-11T10:00:00Z", bytes: 20),
                   video("c", date: "2025-01-12T10:00:00Z", bytes: 40)]
        let dec = video("d", date: "2024-12-05T10:00:00Z", bytes: 80)
        let m = AppModel()
        m.months = AppModel.group(jan + [dec])
        let janMonth = m.months.first { $0.id == "2025-01" }!
        let decMonth = m.months.first { $0.id == "2024-12" }!

        m.toggleMonth("2025-01")
        XCTAssertEqual(m.state(of: janMonth), .all)
        m.toggleVideo(jan[1].id)                                   // leave b out
        XCTAssertEqual(m.state(of: janMonth), .some)
        XCTAssertEqual(m.selectedItems.map(\.id), [jan[0].id, jan[2].id], "b stays in Photos")
        XCTAssertEqual(m.selectedBytes, 50)
        XCTAssertEqual(m.selectedCount, 2)
        XCTAssertEqual(m.pickedCount(in: janMonth), 2)

        m.toggleMonth("2025-01")                                   // partly ticked month fills up
        XCTAssertEqual(m.state(of: janMonth), .all)
        m.toggleMonth("2025-01")                                   // full month empties
        XCTAssertEqual(m.state(of: janMonth), .none)
        XCTAssertEqual(m.selectedCount, 0)

        m.toggleVideo(dec.id)                                      // one video without its month
        XCTAssertEqual(m.state(of: decMonth), .all)
        m.toggleVideo(jan[2].id)
        XCTAssertEqual(m.selectedMonths.map(\.id), ["2025-01", "2024-12"])
        XCTAssertEqual(m.selectedItems.map(\.id), [dec.id, jan[2].id], "copies run oldest first")
        XCTAssertEqual(m.neededBytes, Int64(Double(120) * 1.05))
    }

    func testDurationAndCounts() {
        XCTAssertEqual(Fmt.duration(7), "0:07")
        XCTAssertEqual(Fmt.duration(3725), "1:02:05")
        XCTAssertEqual(Fmt.videos(1), "1 video")
        XCTAssertEqual(Fmt.videos(3), "3 videos")
    }
}

final class ManifestRobustnessTests: XCTestCase {
    func testBrokenManifestNeverCrashes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vf-broken-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (i, text) in ["", ",,,\n,,", "\"unclosed,quote\nA,B", "uuid,uuid,file\nX\n", "\u{FEFF}uuid,file,sha256,verified\nA,/x,h,yes\n"].enumerated() {
            try Data(text.utf8).write(to: dir.appendingPathComponent("videoferry-manifest-\(i).csv"))
        }
        _ = Manifest.knownFiles(in: dir)   // must simply not crash
    }

    func testParseHandlesCRLFQuotesAndUnicode() {
        let rows = Manifest.parse("a,b\r\n\"x, \"\"y\"\"\",Zoë 🎿\r\n")
        XCTAssertEqual(rows, [["a", "b"], ["x, \"y\"", "Zoë 🎿"]])
    }
}


final class ArchiveTests: XCTestCase {
    var dir: URL!
    var root: URL { dir.appendingPathComponent("videoferry", isDirectory: true) }
    let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("vf-archive-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: dir) }

    func put(_ rel: String, _ text: String = "video") throws -> URL {
        let url = root.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func log(_ rows: [(uuid: String, file: String, sha: String)], name: String = "videoferry-manifest-20260101-000000.csv") throws {
        let h = Manifest.cliFields.joined(separator: ",")
        let body = rows.map { "\($0.uuid),,,\($0.file),\($0.sha),,,5,yes,yes,Copied" }.joined(separator: "\n")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("\(h)\n\(body)\n".utf8).write(to: root.appendingPathComponent(name))
    }

    func testFolderNamesAreSafeAndNeverLookLikeAYear() {
        XCTAssertEqual(Archive.folderName(for: " Renée "), "Renée")
        XCTAssertEqual(Archive.folderName(for: "a/b:c"), "a-b-c")
        XCTAssertEqual(Archive.folderName(for: ".hidden"), "hidden")
        XCTAssertEqual(Archive.folderName(for: "2024"), "2024 videos")
        XCTAssertEqual(Archive.folderName(for: "   "), "Videos")
    }

    func testOnePersonLibraryUsesYearFolders() throws {
        XCTAssertEqual(Archive.state(of: root), .empty)
        let r = try Archive.prepare(root: root, plan: .init(mode: .single, person: "Sam"))
        XCTAssertEqual(r.base, root)
        XCTAssertEqual(r.info.people, ["Sam"])
        XCTAssertEqual(Archive.state(of: root), .library(r.info))
        let item = EngineTests().video(date: "2026-08-14T18:30:12Z")
        XCTAssertEqual(TransferEngine.targetFile(for: item, in: r.base, owners: [:]).path,
                       root.appendingPathComponent("2026/2026-08/\(item.targetName)").path)
    }

    func testSeveralPeopleEachGetTheirOwnFolder() throws {
        let sam = try Archive.prepare(root: root, plan: .init(mode: .family, person: "Sam"))
        XCTAssertEqual(sam.base, root.appendingPathComponent("Sam", isDirectory: true))
        let alex = try Archive.prepare(root: root, plan: .init(mode: .family, person: "Alex"))
        XCTAssertEqual(alex.base, root.appendingPathComponent("Alex", isDirectory: true))
        XCTAssertEqual(alex.info.people, ["Sam", "Alex"])
        XCTAssertEqual(alex.info.id, sam.info.id, "same library")
    }

    func testOnePersonLibraryBecomesFamilyAndLogsFollowTheFiles() throws {
        try Archive.prepare(root: root, plan: .init(mode: .single, person: "Alex"))
        let old = try put("2026/2026-08/2026-08-14_183012_IMG_1.MOV")
        try log([("A", old.path, "h1")])
        XCTAssertNotNil(Manifest.knownFiles(in: root)[old.path])

        let r = try Archive.prepare(root: root, plan: .init(mode: .family, person: "Sam", existingOwner: "Alex"))
        let moved = root.appendingPathComponent("Alex/2026/2026-08/2026-08-14_183012_IMG_1.MOV")
        XCTAssertTrue(fm.fileExists(atPath: moved.path))
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("2026").path), "empty year folder cleaned up")
        XCTAssertEqual(Manifest.knownFiles(in: root)[moved.path], .init(uuid: "A", sha: "h1"), "resume and protection still work")
        XCTAssertEqual(r.info.mode, .family)
        XCTAssertEqual(r.info.people, ["Alex", "Sam"])
        XCTAssertEqual(r.base, root.appendingPathComponent("Sam", isDirectory: true))
    }

    func testDriveFromEarlierVersionIsAdoptedOrMovedForSeveralPeople() throws {
        let old = try put("2025/2025-05/2025-05-01_100000_IMG_2.MOV")
        try log([("B", old.path, "h2")])
        XCTAssertEqual(Archive.state(of: root), .legacy)
        let single = try Archive.prepare(root: root, plan: .init(mode: .single, person: "Sam"))
        XCTAssertEqual(single.base, root)
        XCTAssertTrue(fm.fileExists(atPath: old.path), "one person: nothing moves")

        try fm.removeItem(at: Archive.infoURL(root))
        XCTAssertEqual(Archive.state(of: root), .legacy)
        let family = try Archive.prepare(root: root, plan: .init(mode: .family, person: "Sam", existingOwner: "Alex"))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Alex/2025/2025-05/2025-05-01_100000_IMG_2.MOV").path))
        XCTAssertEqual(family.info.people, ["Alex", "Sam"])
    }

    func testMirrorDriveIsRefused() throws {
        var info = LibraryInfo(mode: .single, people: ["Sam"])
        info.role = .mirror
        try Archive.write(info, to: root)
        XCTAssertThrowsError(try Archive.prepare(root: root, plan: .init(mode: .single, person: "Sam")))
    }

    func testOldSettingsFileWithMissingFieldsStillOpens() throws {
        try fm.createDirectory(at: Archive.hidden(root), withIntermediateDirectories: true)
        try Data(#"{"mode":"family","people":["Sam"]}"#.utf8).write(to: Archive.infoURL(root))
        XCTAssertEqual(Archive.read(root)?.people, ["Sam"])
        XCTAssertEqual(Archive.read(root)?.role, .main)
    }

    func testResolveFindsFilesLoggedUnderAnotherDriveName() throws {
        let fam = try put("Alex/2026/2026-08/x.mov")
        let one = try put("2025/2025-01/y.mov")
        XCTAssertEqual(Archive.resolve(file: "/Volumes/Old T7/videoferry/Alex/2026/2026-08/x.mov", path: "", root: root)?.path, fam.path)
        XCTAssertEqual(Archive.resolve(file: "/Volumes/Old T7/videoferry/2025/2025-01/y.mov", path: "", root: root)?.path, one.path)
        XCTAssertEqual(Archive.resolve(file: "/elsewhere/z.mov", path: "Alex/2026/2026-08/x.mov", root: root)?.path, fam.path, "path column wins")
        XCTAssertNil(Archive.resolve(file: "", path: "", root: root))
    }

    func testMergeNeverOverwrites() throws {
        let src = try put("a/2026/clash.mov", "new")
        let dst = try put("b/2026/clash.mov", "old")
        _ = try put("a/2026/only.mov", "only")
        try Archive.merge(root.appendingPathComponent("a/2026"), into: root.appendingPathComponent("b/2026"))
        XCTAssertEqual(try String(contentsOf: dst, encoding: .utf8), "old")
        XCTAssertEqual(try String(contentsOf: src, encoding: .utf8), "new", "the clashing file stays where it was")
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("b/2026/only.mov").path))
    }

    func testIdenticalVideoIsStoredOnce() throws {
        let alex = try put("Alex/2026/2026-08/v.mov", "same bytes")
        let fresh = try put("Sam/2026/2026-08/v.mov", "same bytes")
        let other = try put("Sam/2026/2026-08/w.mov", "other bytes!")
        XCTAssertEqual(TransferEngine.twin(of: "h", size: FileStat.size(fresh), besides: fresh, in: ["h": alex]), alex)
        XCTAssertNil(TransferEngine.twin(of: "h", size: FileStat.size(other), besides: other, in: ["h": alex]), "size must match")
        XCTAssertNil(TransferEngine.twin(of: "h", size: FileStat.size(alex), besides: alex, in: ["h": alex]), "not itself")
        XCTAssertNil(TransferEngine.twin(of: "", size: FileStat.size(fresh), besides: fresh, in: ["": alex]), "no hash, no twin")
    }

    func testSharedFileKeepsItsFirstOwner() throws {
        let f = try put("Alex/2026/2026-08/v.mov")
        try log([("A", f.path, "same"), ("B", f.path, "same")])
        XCTAssertEqual(Manifest.knownFiles(in: root)[f.path]?.uuid, "A")
    }

    func testDeletesAreLoggedButNeverCountAsFiles() throws {
        var v = EngineTests().video(name: "IMG_9.MOV")
        v.isFavorite = false
        v.albums = ["Ski", "Family"]
        let url = root.appendingPathComponent("videoferry-manifest-1.csv")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        Manifest.write([], deletes: [v], root: root, person: "Sam", to: url)
        let rows = Manifest.parse(try String(contentsOf: url, encoding: .utf8))
        let col = Manifest.columns(rows[0])
        XCTAssertEqual(rows[1][col["action"]!], "delete")
        XCTAssertEqual(rows[1][col["albums"]!], "Ski | Family")
        XCTAssertEqual(rows[1][col["verified"]!], "no")
        XCTAssertTrue(Manifest.knownFiles(in: root).isEmpty)
    }
}

final class ChoiceTests: XCTestCase {
    func v(_ id: String, _ duration: Double = 12, bytes: Int64 = 10, date: String = "2026-08-14T18:30:12Z", fav: Bool = false) -> VideoItem {
        var item = EngineTests().video(id, date: date, bytes: bytes)
        item = VideoItem(id: item.id, date: item.date, duration: duration, bytes: bytes, filename: "IMG_\(id).MOV",
                         isLocal: true, hasEdit: false, editExtension: "mov", isFavorite: fav)
        return item
    }

    @MainActor func testMoveAndDeleteExcludeEachOtherAndFavouritesStay() {
        let a = v("a"), b = v("b"), fav = v("f", fav: true)
        let m = AppModel()
        m.months = AppModel.group([a, b, fav])
        m.toggleMonth(a.monthKey)
        XCTAssertEqual(m.selectedCount, 3)
        XCTAssertTrue(m.decide(b, .delete))
        XCTAssertEqual(m.decision(b.id), .delete)
        XCTAssertEqual(m.selectedCount, 2, "a video marked for deletion is never also moved")
        XCTAssertEqual(m.deleteItems.map(\.id), [b.id])
        XCTAssertEqual(m.state(of: m.months[0]), .all, "the month counts as fully ticked without the deleted one")
        XCTAssertFalse(m.decide(fav, .delete), "favourites can't be deleted without a copy")
        XCTAssertEqual(m.decision(fav.id), .move)
        m.toggleMonth(a.monthKey)
        XCTAssertEqual(m.selectedCount, 0)
        XCTAssertEqual(m.deleteCount, 1, "unticking the month leaves delete marks alone")
        m.toggleMonth(a.monthKey)
        XCTAssertFalse(m.picked.contains(b.id), "ticking the month skips videos marked for deletion")
        m.setVideo(b.id, true)
        XCTAssertEqual(m.decision(b.id), .move, "ticking its circle takes the delete mark off")
        m.toggleDelete(a)
        m.toggleDelete(a)
        XCTAssertEqual(m.decision(a.id), .keep)
    }

    @MainActor func testOnlyDeletesSkipTheDrive() {
        let a = v("a")
        let m = AppModel()
        m.months = AppModel.group([a])
        m.stage = .browse
        m.decide(a, .delete)
        m.continueFromBrowse()
        XCTAssertEqual(m.stage, .confirmDelete)
    }

    @MainActor func testSuggestions() {
        let short = v("s", 1.4)
        let d1 = v("d1", 33.3, bytes: 500, date: "2025-01-01T10:00:00Z")
        let d2 = v("d2", 33.3, bytes: 500, date: "2025-06-01T10:00:00Z")      // same length and size, months apart
        let n1 = v("n1", 20.0, bytes: 100, date: "2025-02-01T10:00:00Z")
        let n2 = v("n2", 20.0, bytes: 900, date: "2025-02-01T10:01:30Z")      // same length, 90 s apart
        let far = v("far", 20.0, bytes: 300, date: "2025-03-01T10:00:00Z")    // same length, other day, other size
        let big = v("big", 50, bytes: 9_000)
        let s = AppModel.suggestions(for: [short, d1, d2, n1, n2, far, big])
        XCTAssertEqual(s.first { $0.id == "s:short" }?.items.map(\.id), ["s"])
        XCTAssertEqual(Set(s.first { $0.id == "s:dupes" }!.items.map(\.id)), ["d1", "d2", "n1", "n2"])
        XCTAssertEqual(s.first { $0.id == "s:big" }?.items.first?.id, "big")
    }

    @MainActor func testPlanFollowsTheLibraryOnTheDrive() {
        let m = AppModel()
        m.months = AppModel.group([v("a")])
        m.picked = ["a"]
        m.destination = Destination(id: "/Volumes/T7", name: "T7", folder: URL(fileURLWithPath: "/Volumes/T7/videoferry"),
                                    free: 1 << 40, capacity: 1 << 40, format: "APFS", isVolume: true)
        m.libraryState = .library(LibraryInfo(mode: .single, people: ["Alex"]))
        m.personName = "Alex"
        XCTAssertEqual(m.plan, Archive.Plan(mode: .single, person: "Alex"))
        XCTAssertNil(m.planNote)
        XCTAssertEqual(m.plannedPath, "T7 › videoferry › 2026 › 2026-08")
        m.personName = "Sam"
        XCTAssertEqual(m.plan, Archive.Plan(mode: .family, person: "Sam", existingOwner: "Alex"))
        XCTAssertNotNil(m.planNote?.range(of: "Alex's videos move into a folder named Alex"))
        XCTAssertEqual(m.plannedPath, "T7 › videoferry › Sam › 2026 › 2026-08")
        m.libraryState = .library(LibraryInfo(mode: .family, people: ["Alex", "Sam"]))
        XCTAssertEqual(m.plan, Archive.Plan(mode: .family, person: "Sam"))
        XCTAssertNil(m.planNote)
        m.personName = "  "
        XCTAssertNotNil(m.libraryProblem)
    }
}

final class LibraryTests: XCTestCase {
    var dir: URL!
    var root: URL { dir.appendingPathComponent("videoferry", isDirectory: true) }
    let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("vf-library-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: dir) }

    func put(_ rel: String, _ text: String, in base: URL? = nil) throws -> URL {
        let url = (base ?? root).appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func sha(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).hex }

    /// A family library: Alex has two videos, Sam shares one of them (stored once) and has a favourite of his own.
    func makeLibrary() throws -> LibraryInfo {
        let (info, _) = try Archive.prepare(root: root, plan: Archive.Plan(mode: .family, person: "Alex"))
        _ = try Archive.prepare(root: root, plan: Archive.Plan(mode: .family, person: "Sam"))
        _ = try put("Alex/2026/2026-08/2026-08-14_183012_IMG_1.MOV", "one")
        _ = try put("Alex/2026/2026-07/2026-07-01_100000_IMG_2.MOV", "two")
        _ = try put("Sam/2026/2026-06/2026-06-01_100000_IMG_3.MOV", "three")
        let h = Manifest.fields.joined(separator: ",")
        func row(_ uuid: String, _ path: String, _ text: String, _ date: String, person: String, fav: String = "no", albums: String = "", lat: String = "") -> String {
            let cols: [String: String] = ["uuid": uuid, "date": date, "sha256": sha(text), "bytes": "\(text.utf8.count)", "copied": "yes",
                                          "verified": "yes", "note": "Copied", "path": path, "person": person, "action": "move",
                                          "name": (path as NSString).lastPathComponent, "duration": "12.5", "favorite": fav,
                                          "albums": albums, "latitude": lat, "longitude": lat.isEmpty ? "" : "11.5"]
            return Manifest.fields.map { cols[$0] ?? "" }.joined(separator: ",")
        }
        let alex = [row("A1", "Alex/2026/2026-08/2026-08-14_183012_IMG_1.MOV", "one", "2026-08-14T18:30:12Z", person: "Alex", albums: "Holidays", lat: "48.1"),
                    row("A2", "Alex/2026/2026-07/2026-07-01_100000_IMG_2.MOV", "two", "2026-07-01T10:00:00Z", person: "Alex"),
                    row("A9", "Alex/2026/2026-05/gone.MOV", "gone", "2026-05-01T10:00:00Z", person: "Alex")]
        let sam = [row("S1", "Alex/2026/2026-08/2026-08-14_183012_IMG_1.MOV", "one", "2026-08-14T18:30:12Z", person: "Sam", fav: "yes", albums: "Garden"),
                   row("S3", "Sam/2026/2026-06/2026-06-01_100000_IMG_3.MOV", "three", "2026-06-01T10:00:00Z", person: "Sam", fav: "yes")]
        try Data("\(h)\n\(alex.joined(separator: "\n"))\n".utf8).write(to: root.appendingPathComponent("videoferry-manifest-20260801-000000.csv"))
        try Data("\(h)\n\(sam.joined(separator: "\n"))\n".utf8).write(to: root.appendingPathComponent("videoferry-manifest-20260901-000000.csv"))
        return Archive.read(root) ?? info
    }

    func testCatalogMergesSharedVideosAndDropsMissingFiles() throws {
        let info = try makeLibrary()
        let items = Catalog.read(root: root, info: info)
        XCTAssertEqual(items.map(\.name), ["2026-08-14_183012_IMG_1.MOV", "2026-07-01_100000_IMG_2.MOV", "2026-06-01_100000_IMG_3.MOV"])
        let shared = items[0]
        XCTAssertEqual(shared.people, ["Alex", "Sam"])
        XCTAssertEqual(Set(shared.albums), ["Holidays", "Garden"])
        XCTAssertTrue(shared.favorite)
        XCTAssertEqual(shared.latitude, 48.1)
        XCTAssertEqual(shared.duration, 12.5)
        XCTAssertEqual(items[2].people, ["Sam"])
    }

    func testHeartChangesOnTheDriveWinOverTheLog() throws {
        var info = try makeLibrary()
        info.favorites["Sam/2026/2026-06/2026-06-01_100000_IMG_3.MOV"] = false
        info.favorites["Alex/2026/2026-07/2026-07-01_100000_IMG_2.MOV"] = true
        try Archive.write(info, to: root)
        let items = Catalog.read(root: root, info: Archive.read(root))
        XCTAssertEqual(items.filter(\.favorite).map(\.name).sorted(), ["2026-07-01_100000_IMG_2.MOV", "2026-08-14_183012_IMG_1.MOV"])
    }

    func testCatalogFindsVideosAfterTheDriveWasRenamed() throws {
        let info = try makeLibrary()
        let moved = dir.appendingPathComponent("renamed/videoferry", isDirectory: true)
        try fm.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: root, to: moved)
        XCTAssertEqual(Catalog.read(root: moved, info: info).count, 3)
    }

    @MainActor func testCheckFindsADamagedVideo() async throws {
        let info = try makeLibrary()
        let items = Catalog.read(root: root, info: info)
        let check = DriveCheck()
        await check.run(items: items, root: root)
        XCTAssertEqual(check.done, 3)
        XCTAssertTrue(check.problems.isEmpty)
        try Data("tw0".utf8).write(to: root.appendingPathComponent("Alex/2026/2026-07/2026-07-01_100000_IMG_2.MOV"))
        await check.run(items: items, root: root)
        XCTAssertEqual(check.problems.map(\.name), ["2026-07-01_100000_IMG_2.MOV"])
    }

    @MainActor func testMirrorCopiesChecksAndCatchesUp() async throws {
        let info = try makeLibrary()
        let items = Catalog.read(root: root, info: info)
        let target = dir.appendingPathComponent("Archive/videoferry", isDirectory: true)
        XCTAssertNil(MirrorJob.refusal(target: target, libraryID: info.id))
        let job = MirrorJob()
        await job.run(items: items, from: root, to: target, targetName: "Archive", info: info)
        XCTAssertEqual(job.copied, 3)
        XCTAssertTrue(job.problems.isEmpty)
        XCTAssertEqual(Archive.read(target)?.role, .mirror)
        XCTAssertEqual(Archive.read(target)?.id, info.id)
        XCTAssertEqual(Archive.read(root)?.mirroredCount, 3)
        XCTAssertEqual(Archive.read(root)?.mirrorName, "Archive")
        XCTAssertEqual(Catalog.read(root: target, info: Archive.read(target)).count, 3)
        // the main drive refuses nothing, the mirror refuses new copies
        XCTAssertThrowsError(try Archive.prepare(root: target, plan: Archive.Plan(mode: .family, person: "Alex")))
        // a second run copies only what's new
        _ = try put("Sam/2026/2026-09/new.MOV", "four")
        var more = items
        more.append(StoredVideo(path: "Sam/2026/2026-09/new.MOV", editedPath: nil, uuid: "S4", people: ["Sam"], date: Date(), duration: 1,
                                bytes: 4, sha: sha("four"), editedSha: nil, name: "new.MOV", favorite: false, albums: [], latitude: nil,
                                longitude: nil, thumb: ""))
        await job.run(items: more, from: root, to: target, targetName: "Archive", info: Archive.read(root))
        XCTAssertEqual(job.copied, 1)
        XCTAssertEqual(Archive.read(root)?.mirroredCount, 4)
    }

    @MainActor func testMirrorNeverKeepsABadCopy() async throws {
        let info = try makeLibrary()
        var items = Catalog.read(root: root, info: info)
        items[1].sha = sha("something else")
        let target = dir.appendingPathComponent("Archive/videoferry", isDirectory: true)
        let job = MirrorJob()
        await job.run(items: items, from: root, to: target, targetName: "Archive", info: info)
        XCTAssertEqual(job.problems.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: target.appendingPathComponent(items[1].path).path))
        XCTAssertNil(Archive.read(root)?.mirroredAt, "a mirror with problems is not marked up to date")
    }

    func testMirrorRefusesAnotherLibrary() throws {
        let info = try makeLibrary()
        let other = dir.appendingPathComponent("Other/videoferry", isDirectory: true)
        _ = try Archive.prepare(root: other, plan: Archive.Plan(mode: .single, person: "Kim"))
        XCTAssertNotNil(MirrorJob.refusal(target: other, libraryID: info.id))
        _ = try put("2026/2026-01/old.MOV", "x", in: dir.appendingPathComponent("Old/videoferry"))
        XCTAssertNotNil(MirrorJob.refusal(target: dir.appendingPathComponent("Old/videoferry"), libraryID: info.id))
    }

    func testNearbyVideosShareOnePin() {
        func item(_ n: Int, _ lat: Double, _ lon: Double) -> StoredVideo {
            StoredVideo(path: "p\(n)", editedPath: nil, uuid: "\(n)", people: [], date: Date(timeIntervalSince1970: Double(n)), duration: 1,
                        bytes: 1, sha: "", editedSha: nil, name: "", favorite: false, albums: [], latitude: lat, longitude: lon, thumb: "")
        }
        let home = (0..<50).map { item($0, 48.137 + Double($0) * 0.00001, 11.575) }
        let trip = [item(100, 43.7, 7.26), item(101, 43.7001, 7.2601)]
        let made = PlaceCluster.make(home + trip)
        XCTAssertEqual(made.clusters.count, 2)
        XCTAssertEqual(made.clusters.map(\.items.count).sorted(), [2, 50])
        XCTAssertEqual(made.clusters.first { $0.items.count == 50 }?.items.first?.uuid, "49", "newest first")
    }
}
