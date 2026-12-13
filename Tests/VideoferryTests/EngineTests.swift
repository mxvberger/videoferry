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
        Manifest.write([rec], to: url)
        let rows = Manifest.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0], Manifest.fields)
        XCTAssertEqual(rows[1][0], item.id)
        XCTAssertEqual(rows[1][3], rec.file.path)
        XCTAssertEqual(rows[1][4], "abc")
        XCTAssertEqual(rows[1][10], "Copied, then checked")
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
