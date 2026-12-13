import AppKit
import AVFoundation
import Photos
import SwiftUI

@main
enum Entry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            Snapshot.run(outDir: URL(fileURLWithPath: args[i + 1]))
            return
        }
        if let i = args.firstIndex(of: "--playtest"), i + 2 < args.count {
            PlayTest.run(video: URL(fileURLWithPath: args[i + 1]), out: URL(fileURLWithPath: args[i + 2]))
            return
        }
        if args.contains("--clicktest") {
            ClickTest.run()
            return
        }
        if let i = args.firstIndex(of: "--librarytest"), i + 2 < args.count {
            LibraryTest.run(root: URL(fileURLWithPath: args[i + 1]), mirror: URL(fileURLWithPath: args[i + 2]))
        }
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            SelfTest.run(dest: URL(fileURLWithPath: args[i + 1]), person: i + 2 < args.count ? args[i + 2] : "Selftest")
            return
        }
        VideoferryApp.main()
    }
}

struct VideoferryApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("videoferry", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 920, minHeight: 620)
                .task { await model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

enum Brand {
    static let accent = Color(red: 0.16, green: 0.40, blue: 0.98)
}

// MARK: - Demo data (screenshots only)

enum Demo {
    static let tints: [(Color, Color)] = [
        (Color(red: 0.55, green: 0.62, blue: 0.70), Color(red: 0.20, green: 0.24, blue: 0.30)),
        (Color(red: 0.78, green: 0.66, blue: 0.52), Color(red: 0.30, green: 0.24, blue: 0.20)),
        (Color(red: 0.52, green: 0.66, blue: 0.60), Color(red: 0.16, green: 0.26, blue: 0.24)),
        (Color(red: 0.70, green: 0.58, blue: 0.66), Color(red: 0.26, green: 0.20, blue: 0.26)),
        (Color(red: 0.62, green: 0.70, blue: 0.78), Color(red: 0.18, green: 0.22, blue: 0.34)),
        (Color(red: 0.80, green: 0.72, blue: 0.58), Color(red: 0.36, green: 0.28, blue: 0.18)),
    ]

    static func placeholder(for id: String) -> some View {
        let t = tints[abs(id.hashValue) % tints.count]
        return LinearGradient(colors: [t.0, t.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @MainActor static func model(stage: Stage) -> AppModel {
        let m = AppModel()
        m.isDemo = true
        let cal = Calendar.current
        let spec: [(Int, Int, Int, Double)] = [
            (2026, 11, 34, 2.7), (2026, 10, 41, 2.5), (2026, 9, 17, 1.8), (2026, 8, 29, 2.5),
            (2026, 7, 20, 2.4), (2026, 6, 12, 0.4), (2026, 1, 56, 0.9),
            (2025, 12, 54, 0.8), (2025, 9, 146, 1.0), (2025, 7, 12, 1.1), (2025, 5, 8, 0.1),
        ]
        var items: [VideoItem] = []
        for (y, mo, n, gb) in spec {
            for k in 0..<n {
                let day = 1 + (k * 7) % 27
                let date = cal.date(from: DateComponents(year: y, month: mo, day: day, hour: 9 + k % 10, minute: k % 60))!
                items.append(VideoItem(
                    id: "demo-\(y)-\(mo)-\(k)", date: date, duration: k % 13 == 5 ? 1.4 : Double(6 + (k * 37) % 170),
                    bytes: Int64(gb * 1_000_000_000 / Double(n)), filename: "IMG_\(4000 + k).MOV",
                    isLocal: (k + mo) % 4 != 0, hasEdit: k % 9 == 0, editExtension: "mov",
                    isFavorite: k % 7 == 2, albums: k % 5 == 0 ? ["Holidays"] : [],
                    latitude: 47.0 + Double(k % 9) * 0.3, longitude: 10.0 + Double(k % 7) * 0.4, width: 1920, height: 1080))
            }
        }
        m.months = AppModel.group(items)
        m.suggestions = AppModel.suggestions(for: items)
        let lib = m.library
        lib.isDemo = true
        lib.loaded = true
        var libInfo = LibraryInfo(mode: .family, people: ["Alex", "Sam"])
        libInfo.mirroredAt = cal.date(from: DateComponents(year: 2026, month: 11, day: 29))
        libInfo.mirrorName = "Archive"
        libInfo.mirroredCount = 300
        lib.source = LibrarySource(id: "demo", name: "Samsung T7", root: URL(fileURLWithPath: "/Volumes/Samsung T7/videoferry"), info: libInfo)
        lib.sources = [lib.source!]
        lib.items = items.filter { $0.monthKey < "2026-07" }.enumerated().map { n, v in
            StoredVideo(path: "\(n % 3 == 0 ? "Alex" : "Sam")/\(v.monthKey.prefix(4))/\(v.monthKey)/\(v.targetName)", editedPath: nil, uuid: v.id,
                        people: n % 17 == 0 ? ["Alex", "Sam"] : [n % 3 == 0 ? "Alex" : "Sam"], date: v.date, duration: v.duration,
                        bytes: v.bytes, sha: "demo\(n)", editedSha: nil, name: v.filename, favorite: v.isFavorite,
                        albums: n % 6 == 0 ? ["Holidays"] : n % 10 == 1 ? ["Garden"] : [], latitude: v.latitude, longitude: v.longitude, thumb: "")
        }.sorted { $0.date > $1.date }
        let demoPick: Set<String> = ["2026-08", "2026-07", "2026-10"]
        m.picked = Set(items.filter { demoPick.contains($0.monthKey) }.map(\.id))
        m.picked.subtract(["demo-2026-8-3", "demo-2026-8-11", "demo-2026-8-4", "demo-2026-8-6"])
        m.marked = ["demo-2026-8-4", "demo-2026-8-6"]
        m.personName = "Sam"
        m.libraryState = .library(LibraryInfo(mode: .single, people: ["Alex"]))
        m.focus = "2026-08"
        m.volumes = [
            Destination(id: "/Volumes/Samsung T7", name: "Samsung T7", folder: URL(fileURLWithPath: "/Volumes/Samsung T7/videoferry"),
                        free: 812_000_000_000, capacity: 1_000_000_000_000, format: "APFS", isVolume: true),
            Destination(id: "/Volumes/Archive", name: "Archive", folder: URL(fileURLWithPath: "/Volumes/Archive/videoferry"),
                        free: 214_000_000_000, capacity: 2_000_000_000_000, format: "ExFAT", isVolume: true),
        ]
        m.destination = m.volumes[0]
        let job = TransferJob()
        job.deletes = m.deleteItems
        let sel = m.selectedItems
        job.total = sel.count
        job.bytesTotal = sel.reduce(0) { $0 + $1.bytes }
        if stage == .transfer {
            job.done = 31
            job.bytesDone = Int64(Double(job.bytesTotal) * 0.41)
            job.current = "IMG_4031.MOV"
            job.startedAt = Date().addingTimeInterval(-95)
        } else {
            job.phase = .finished
            job.records = sel.map { var r = CopyRecord(item: $0, file: URL(fileURLWithPath: "/tmp/x")); r.copied = true; r.verified = true; return r }
            job.done = sel.count
            job.verified = sel.count
        }
        m.job = job
        m.removed = stage == .done
        m.movedCount = sel.count
        m.movedBytes = sel.reduce(0) { $0 + $1.bytes }
        m.deletedCount = job.deletes.count
        m.deletedBytes = job.deleteBytes
        m.stage = stage
        return m
    }
}

// MARK: - Offscreen clicks on the browse screen with demo data: circle toggles, picture plays

/// Reads a real library, checks every video, mirrors it and reads the mirror back. Never touches Photos.
enum LibraryTest {
    @MainActor static func run(root: URL, mirror: URL) {
        Task { @MainActor in
            let info = Archive.read(root)
            let items = Catalog.read(root: root, info: info)
            print("library: \(info?.mode.rawValue ?? "none") people \(info?.people ?? []) videos \(items.count)")
            for i in items {
                let thumb = FileManager.default.fileExists(atPath: root.appendingPathComponent(i.thumb).path)
                print("- \(i.name) \(i.people) \(Fmt.duration(i.duration)) edited: \(i.editedPath != nil) thumb: \(thumb) albums: \(i.albums) place: \(i.coordinate != nil)")
            }
            let check = DriveCheck()
            await check.run(items: items, root: root)
            print("check: \(check.done) of \(check.total), problems \(check.problems.count)")
            let job = MirrorJob()
            await job.run(items: items, from: root, to: mirror, targetName: mirror.lastPathComponent, info: info)
            print("mirror: copied \(job.copied), problems \(job.problems.count), role \(Archive.read(mirror)?.role.rawValue ?? "none"), main says \(Archive.read(root)?.mirroredCount ?? 0) mirrored")
            await job.run(items: items, from: root, to: mirror, targetName: mirror.lastPathComponent, info: Archive.read(root))
            print("mirror again: copied \(job.copied)")
            let back = Catalog.read(root: mirror, info: Archive.read(mirror))
            await check.run(items: back, root: mirror)
            print("mirror check: \(back.count) videos, problems \(check.problems.count)")
            let ok = !items.isEmpty && check.problems.isEmpty && job.problems.isEmpty && back.count == items.count
            print(ok ? "LIBRARYTEST OK" : "LIBRARYTEST FAILED")
            exit(ok ? 0 : 1)
        }
        RunLoop.main.run()
    }
}

enum ClickTest {
    /// Set only by --clicktest: month boxes and videos then report where they sit, so the test finds them on any macOS layout.
    nonisolated(unsafe) static var active = false
    nonisolated(unsafe) static var frames: [String: CGRect] = [:]

    @MainActor static func run() {
        active = true
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = Demo.model(stage: .browse)
        let size = NSSize(width: 1180, height: 760)
        let host = NSHostingView(rootView: RootView().environment(model).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        // Borderless: no titlebar, so SwiftUI's coordinates and the window's are the same.
        let window = KeyWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        pump(0.8)
        let aug = model.months.first { $0.id == "2026-08" }!
        guard let first = aug.items.first, let thumb = frames["thumb:\(first.id)"], let boxRect = frames["box:\(aug.title)"] else {
            print("CLICKTEST FAILED: views not found"); return
        }
        let circle = NSPoint(x: thumb.maxX - 19, y: thumb.minY + 19), picture = NSPoint(x: thumb.midX, y: thumb.midY + 20)
        let augustBox = NSPoint(x: boxRect.midX, y: boxRect.midY)
        var ok = true
        func check(_ label: String, _ pass: Bool) { print("\(pass ? "ok  " : "FAIL") \(label)"); ok = ok && pass }

        let start = model.selectedCount
        click(window, host, circle)
        check("circle leaves the video out (\(start) -> \(model.selectedCount))", model.selectedCount == start - 1 && model.review == nil)
        click(window, host, circle)
        check("circle adds it back (\(model.selectedCount))", model.selectedCount == start && model.review == nil)
        click(window, host, picture)
        check("picture opens the player, selection unchanged", model.review != nil && model.selectedCount == start)
        model.review = nil
        pump(0.5)
        if let marked = aug.items.first(where: { model.marked.contains($0.id) }), let f = frames["thumb:\(marked.id)"] {
            let deletes = model.deleteCount
            click(window, host, NSPoint(x: f.minX + 30, y: f.maxY - 18))
            check("red Delete badge takes the mark off (\(deletes) -> \(model.deleteCount))",
                  model.deleteCount == deletes - 1 && model.decision(marked.id) == .keep && model.review == nil)
        } else {
            check("a marked video to click", false)
        }
        let movable = model.movable(aug.items).count
        let before = model.selectedCount, pickedInAug = model.pickedCount(in: aug)
        click(window, host, augustBox)
        check("partly ticked month box fills the month (\(model.selectedCount))",
              model.state(of: aug) == .all && model.selectedCount == before + movable - pickedInAug)
        click(window, host, augustBox)
        check("full month box empties it, delete marks stay (\(model.selectedCount))",
              model.state(of: aug) == .none && model.selectedCount == before - pickedInAug && model.markedCount(aug.items) == 1)
        check("box clicks never open the player", model.review == nil)
        model.mode = .library
        pump(0.8)
        if let item = model.library.sections.first?.items.first, let f = frames["lib:\(item.path)"] {
            click(window, host, NSPoint(x: f.midX, y: f.midY))
            check("library video opens the player at that video", model.library.playback?.items[model.library.playback!.start] == item)
        } else {
            check("library videos found", false)
        }
        print(ok ? "CLICKTEST OK" : "CLICKTEST FAILED")
    }

    @MainActor static func click(_ window: NSWindow, _ host: NSView, _ topLeft: NSPoint) {
        let p = host.convert(host.isFlipped ? topLeft : NSPoint(x: topLeft.x, y: host.bounds.height - topLeft.y), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        // Straight to the window: works the same for a bare binary and the app bundle.
        window.sendEvent(down)
        pump(0.05)
        window.sendEvent(up)
        pump(0.4)
    }

    static func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Acts as the front window, so the first click counts like it does for a person using the app.
    final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }
}

// MARK: - Offscreen screenshots of the real views (no screen access needed)

enum Snapshot {
    @MainActor static func run(outDir: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let shots: [(String, Stage, Bool)] = [
            ("1-browse", .browse, false), ("1-browse-dark", .browse, true), ("2-destination", .destination, false),
            ("3-transfer", .transfer, false), ("4-result", .result, false), ("5-done", .done, false),
            ("6-delete-only", .confirmDelete, false), ("7-review", .browse, false), ("8-suggestion", .browse, false),
            ("9-library", .browse, false), ("9-library-dark", .browse, true), ("10-library-player", .browse, false),
            ("11-mirror", .browse, false), ("12-places", .browse, false),
        ]
        let size = NSSize(width: 1180, height: 760)
        for (name, stage, dark) in shots {
            let model = Demo.model(stage: stage)
            if name == "8-suggestion" { model.focus = "s:dupes" }
            if ["9-library", "9-library-dark", "11-mirror", "12-places"].contains(name) { model.mode = .library }
            if name == "11-mirror" { model.library.selection = .mirror }
            if name == "12-places" { model.library.selection = .places }
            // A real library on disk instead of the demo, to see real thumbnails (VF_LIBRARY=<videoferry folder>).
            if let path = ProcessInfo.processInfo.environment["VF_LIBRARY"], model.mode == .library,
               let source = LibraryFinder.connected(URL(fileURLWithPath: path), name: "Test drive") {
                model.library.isDemo = false
                var opened = false
                Task { @MainActor in await model.library.open(source); opened = true }
                while !opened { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            }
            let root: AnyView
            if name == "7-review", let shelf = model.focusedShelf {
                root = AnyView(ReviewSheet(session: ReviewSession(title: shelf.title, items: shelf.items, start: 3)).environment(model))
            } else if name == "10-library-player" {
                root = AnyView(LibraryPlayer(playback: LibraryPlayback(items: model.library.items, start: 2)).environment(model))
            } else {
                root = AnyView(RootView().environment(model))
            }
            let host = NSHostingView(rootView: root
                .environment(\.controlActiveState, .key)
                .frame(width: size.width, height: size.height))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            window.orderBack(nil)
            for _ in 0..<(model.library.isDemo ? 6 : 20) {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            }
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let url = outDir.appendingPathComponent("\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("wrote", url.path)
            window.orderOut(nil)
        }
    }
}

// MARK: - Renders the preview sheet with a real player offscreen (catches player crashes)

enum PlayTest {
    @MainActor static func run(video: URL, out: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = Demo.model(stage: .browse)
        var item = model.months.first!.items.first!
        var player = AVPlayer(url: video)
        if video.lastPathComponent == "photos" {   // real path: PhotoKit player item for the smallest local video
            let videos = LibraryService.shared.loadVideos()
            guard let pick = videos.filter(\.isLocal).min(by: { $0.bytes < $1.bytes }) else { print("no local video"); return }
            item = pick
            var got: AVPlayerItem?
            var done = false
            LibraryService.shared.playerItem(pick.id) { got = $0; done = true }
            let deadline = Date().addingTimeInterval(20)
            while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            guard let got else { print("no player item"); return }
            player = AVPlayer(playerItem: got)
        }
        player.isMuted = true
        let size = NSSize(width: 900, height: 640)
        let host = NSHostingView(rootView: ReviewSheet(session: ReviewSession(title: "Test", items: [item], start: 0), testPlayer: player).environment(model)
            .frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        print("player status:", player.currentItem?.status.rawValue ?? -1, "time:", player.currentTime().seconds)
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
        }
        player.pause()
        print("PLAYTEST OK")
    }
}

// MARK: - Headless check of the engine against the real library (copies, never deletes)

enum SelfTest {
    @MainActor static func run(dest: URL, person: String) {
        Task { @MainActor in
            print("photos access:", PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue)
            let items = await Task.detached { LibraryService.shared.loadVideos() }.value
            let months = AppModel.group(items)
            print("videos:", items.count, "size:", Fmt.bytes(items.reduce(0) { $0 + $1.bytes }), "months:", months.count,
                  "icloud-only:", items.filter { !$0.isLocal }.count, "edited:", items.filter(\.hasEdit).count)
            let picks = [
                items.filter(\.isLocal).min { $0.bytes < $1.bytes },
                items.filter { !$0.isLocal }.min { $0.bytes < $1.bytes },
                items.filter(\.hasEdit).min { $0.bytes < $1.bytes },
            ].compactMap { $0 }
            let job = TransferJob()
            guard let prepared = try? Archive.prepare(root: dest, plan: Archive.Plan(mode: .family, person: person)) else {
                print("can't prepare the library"); exit(1)
            }
            await TransferEngine.run(items: picks, root: dest, base: prepared.base, person: person, job: job)
            for r in job.records {
                print("-", r.item.filename, r.item.isLocal ? "local" : "icloud", r.item.hasEdit ? "edited" : "", "copied:", r.copied, "verified:", r.verified, r.note)
            }
            if person == "Selftest", let r = job.records.first(where: \.verified), let h = try? FileHandle(forUpdating: r.file) {
                try? h.seek(toOffset: 1000)
                let b = (try? h.read(upToCount: 1))?.first ?? 0
                try? h.seek(toOffset: 1000)
                try? h.write(contentsOf: Data([b ^ 1]))
                try? h.close()
                let v = TransferEngine.verify(r)
                print("after flipping one bit:", v.verified ? "PASSED (bad)" : "caught", "-", v.note)
            }
            print("thumbnails:", job.records.filter { !$0.thumb.isEmpty }.count, "of", job.records.filter(\.verified).count)
            print("library:", prepared.info.mode, prepared.info.people, "base:", prepared.base.path)
            print("manifest:", job.manifest?.path ?? "none")
            exit(0)
        }
        dispatchMain()
    }
}
