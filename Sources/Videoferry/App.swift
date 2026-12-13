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
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            SelfTest.run(dest: URL(fileURLWithPath: args[i + 1]))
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
                    id: "demo-\(y)-\(mo)-\(k)", date: date, duration: Double(6 + (k * 37) % 170),
                    bytes: Int64(gb * 1_000_000_000 / Double(n)), filename: "IMG_\(4000 + k).MOV",
                    isLocal: (k + mo) % 4 != 0, hasEdit: k % 9 == 0, editExtension: "mov"))
            }
        }
        m.months = AppModel.group(items)
        let demoPick: Set<String> = ["2026-08", "2026-07", "2026-10"]
        m.picked = Set(items.filter { demoPick.contains($0.monthKey) }.map(\.id))
        m.picked.subtract(["demo-2026-8-3", "demo-2026-8-11"])
        m.focus = "2026-08"
        m.volumes = [
            Destination(id: "/Volumes/Samsung T7", name: "Samsung T7", folder: URL(fileURLWithPath: "/Volumes/Samsung T7/videoferry"),
                        free: 812_000_000_000, capacity: 1_000_000_000_000, format: "APFS", isVolume: true),
            Destination(id: "/Volumes/Archive", name: "Archive", folder: URL(fileURLWithPath: "/Volumes/Archive/videoferry"),
                        free: 214_000_000_000, capacity: 2_000_000_000_000, format: "ExFAT", isVolume: true),
        ]
        m.destination = m.volumes[0]
        let job = TransferJob()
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
        m.stage = stage
        return m
    }
}

// MARK: - Offscreen clicks on the browse screen with demo data: circle toggles, picture plays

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
        check("circle leaves the video out (\(start) -> \(model.selectedCount))", model.selectedCount == start - 1 && model.preview == nil)
        click(window, host, circle)
        check("circle adds it back (\(model.selectedCount))", model.selectedCount == start && model.preview == nil)
        click(window, host, picture)
        check("picture opens the player, selection unchanged", model.preview != nil && model.selectedCount == start)
        model.preview = nil
        pump(0.5)
        click(window, host, augustBox)
        check("partly ticked month box fills the month (\(model.selectedCount))", model.state(of: aug) == .all && model.selectedCount == start + 2)
        click(window, host, augustBox)
        check("full month box empties it (\(model.selectedCount))", model.state(of: aug) == .none && model.selectedCount == start + 2 - 29)
        check("box clicks never open the player", model.preview == nil)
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
        ]
        let size = NSSize(width: 1180, height: 760)
        for (name, stage, dark) in shots {
            let model = Demo.model(stage: stage)
            let host = NSHostingView(rootView: RootView().environment(model)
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
            for _ in 0..<6 {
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
        let size = NSSize(width: 760, height: 500)
        let host = NSHostingView(rootView: PreviewSheet(item: item, testPlayer: player).environment(model)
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
    @MainActor static func run(dest: URL) {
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
            try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            await TransferEngine.run(items: picks, dest: Volumes.folder(dest), job: job)
            for r in job.records {
                print("-", r.item.filename, r.item.isLocal ? "local" : "icloud", r.item.hasEdit ? "edited" : "", "copied:", r.copied, "verified:", r.verified, r.note)
            }
            if let r = job.records.first(where: \.verified), let h = try? FileHandle(forUpdating: r.file) {
                try? h.seek(toOffset: 1000)
                let b = (try? h.read(upToCount: 1))?.first ?? 0
                try? h.seek(toOffset: 1000)
                try? h.write(contentsOf: Data([b ^ 1]))
                try? h.close()
                let v = TransferEngine.verify(r)
                print("after flipping one bit:", v.verified ? "PASSED (bad)" : "caught", "-", v.note)
            }
            print("manifest:", job.manifest?.path ?? "none")
            exit(0)
        }
        dispatchMain()
    }
}
