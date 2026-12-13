import AVKit
import MapKit
import SwiftUI

enum AppMode: Hashable { case photos, library }

/// Photos (what's still in iCloud) or Library (what's on the drive).
struct ModeSwitch: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        Picker("Show", selection: $m.mode) {
            Text("Photos").tag(AppMode.photos)
            Text("Library").tag(AppMode.library)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        NavigationSplitView {
            LibrarySidebar()
                .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 340)
        } detail: {
            Group {
                if lib.source == nil {
                    LibraryEmpty()
                } else {
                    switch lib.selection ?? .all {
                    case .places: PlacesView()
                    case .check: CheckView()
                    case .mirror: MirrorView()
                    default: LibraryGrid()
                    }
                }
            }
            .overlay(alignment: .bottom) { NoticeBar() }
        }
        .toolbar(removing: .sidebarToggle)
        .sheet(item: Binding(get: { lib.playback }, set: { lib.playback = $0 })) { LibraryPlayer(playback: $0) }
        .task { if !lib.loaded { await lib.refresh() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { await lib.refresh() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await lib.refresh() } }
    }
}

struct LibraryEmpty: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.secondary)
            Text("No library found").font(.title.weight(.semibold))
            Text("Plug in the drive with your videos. It opens here by itself.")
                .foregroundStyle(.secondary)
            Button("Open a library folder…") { model.library.openFolder() }
                .controlSize(.large)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NoticeBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = model.library.notice {
            HStack(spacing: 12) {
                Text(notice).lineLimit(2)
                Button { model.library.notice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
            .padding(.bottom, 20)
            .task(id: notice) {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if model.library.notice == notice { model.library.notice = nil }
            }
        }
    }
}

struct LibrarySidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        List(selection: Binding(get: { lib.selection }, set: { lib.selection = $0 })) {
            if lib.source != nil {
                Section("Library") {
                    row("All videos", "film.stack", lib.items.count).tag(LibraryModel.Section.all)
                    row("Favourites", "heart", lib.items.filter(\.favorite).count).tag(LibraryModel.Section.favorites)
                    row("Places", "map", lib.items.filter { $0.coordinate != nil }.count).tag(LibraryModel.Section.places)
                }
                if lib.people.count > 1 {
                    Section("People") {
                        ForEach(lib.people, id: \.self) { p in
                            row(p, "person.crop.circle", lib.items.filter { $0.people.contains(p) }.count).tag(LibraryModel.Section.person(p))
                        }
                    }
                }
                if !lib.albums.isEmpty {
                    Section("Albums") {
                        ForEach(lib.albums, id: \.name) { a in
                            row(a.name, "rectangle.stack", a.count).tag(LibraryModel.Section.album(a.name))
                        }
                    }
                }
                ForEach(lib.years, id: \.self) { year in
                    Section(year) {
                        ForEach(lib.months.filter { $0.key.hasPrefix(year) }, id: \.key) { m in
                            row(Fmt.monthOnly.string(from: Fmt.startOfMonth(lib.items.first { $0.monthKey == m.key }?.date ?? Date())), nil, m.count)
                                .tag(LibraryModel.Section.month(m.key))
                        }
                    }
                }
                Section("Drive") {
                    row("Check drive", "checkmark.shield", nil).tag(LibraryModel.Section.check)
                    MirrorRow().tag(LibraryModel.Section.mirror)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) { LibraryHeader() }
    }

    private func row(_ title: String, _ symbol: String?, _ count: Int?) -> some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(Brand.accent).frame(width: 22)
            }
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            if let count {
                Text("\(count)").font(.callout).monospacedDigit().foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct MirrorRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        let info = lib.source?.info
        HStack(spacing: 8) {
            Image(systemName: "externaldrive.badge.checkmark").foregroundStyle(Brand.accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mirror")
                Text(MirrorView.status(info: info, count: lib.items.count))
                    .font(.caption)
                    .foregroundStyle(MirrorView.behind(info: info, count: lib.items.count) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

struct LibraryHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        VStack(alignment: .leading, spacing: 12) {
            ModeSwitch()
            if let s = lib.source {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(s.connected ? Color.green : Color.secondary).frame(width: 8, height: 8)
                        Text(s.connected ? (s.isMirror ? "\(s.name) · mirror" : s.name) : "\(s.name) · not connected")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(Fmt.bytes(lib.totalBytes))
                        .font(.system(size: 30, weight: .bold))
                        .monospacedDigit()
                    Text(Fmt.videos(lib.items.count) + (lib.people.count > 1 ? " · \(lib.people.formatted(.list(type: .and)))" : ""))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !s.connected {
                    Text("Browse only. Plug in \(s.name) to watch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if lib.sources.count > 1 {
                    Picker("Library", selection: Binding(get: { lib.source?.id ?? "" },
                                                         set: { id in if let s = lib.sources.first(where: { $0.id == id }) { Task { await lib.open(s) } } })) {
                        ForEach(lib.sources) { s in Text(s.connected ? s.name : "\(s.name) (not connected)").tag(s.id) }
                    }
                    .labelsHidden()
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }
}

struct LibraryGrid: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        let list = lib.visible
        let showPeople = lib.people.count > 1
        if lib.loading && lib.items.isEmpty {
            ProgressView("Reading the library…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(lib.title).font(.system(size: 30, weight: .bold))
                            Text("\(Fmt.videos(list.count)) · \(Fmt.bytes(list.reduce(0) { $0 + $1.bytes }))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        SearchField(text: Binding(get: { lib.search }, set: { lib.search = $0 }))
                            .frame(width: 240)
                    }
                    if list.isEmpty {
                        Text(lib.search.isEmpty ? "No videos here yet." : "Nothing matches “\(lib.search)”.")
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                            .frame(maxWidth: .infinity)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 10)], spacing: 10, pinnedViews: [.sectionHeaders]) {
                        ForEach(lib.sections, id: \.key) { section in
                            Section {
                                ForEach(section.items) { item in
                                    Button { lib.play(item, in: list) } label: { LibraryCell(item: item, showPeople: showPeople) }
                                        .buttonStyle(.plain)
                                }
                            } header: {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(section.title).font(.title3.weight(.semibold))
                                    Text(Fmt.videos(section.items.count)).font(.callout).foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.vertical, 8)
                                .background(.background)
                            }
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 34)
                .padding(.bottom, 24)
            }
            .background(.background)
        }
    }
}

struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search month, album, name", text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct LibraryCell: View {
    @Environment(AppModel.self) private var model
    let item: StoredVideo
    var showPeople = false
    @State private var hover = false

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { LibraryThumb(item: item).scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Text(Fmt.duration(item.duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(7)
            }
            .overlay(alignment: .topLeading) {
                if item.favorite {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 2)
                        .padding(8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if showPeople, let p = item.people.first {
                    Text(item.people.count > 1 ? "\(p) +\(item.people.count - 1)" : p)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(7)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.06))
            }
            .scaleEffect(hover ? 1.02 : 1)
            .shadow(color: .black.opacity(hover ? 0.18 : 0), radius: 10, y: 4)
            .animation(.smooth(duration: 0.18), value: hover)
            .onHover { hover = $0 }
            .contentShape(Rectangle())
            .background {
                if ClickTest.active {
                    GeometryReader { g in Color.clear.onAppear { ClickTest.frames["lib:\(item.path)"] = g.frame(in: .global) } }
                }
            }
            .accessibilityLabel("Video, \(Fmt.duration(item.duration)), \(Fmt.day.string(from: item.date))")
    }
}

struct LibraryThumb: View {
    @Environment(AppModel.self) private var model
    let item: StoredVideo
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable() } else { Demo.placeholder(for: item.path) }
        }
        .task(id: item.path) {
            let lib = model.library
            guard !lib.isDemo else { return }
            image = await ThumbStore.shared.image(for: item, libraryID: lib.libraryID, root: lib.source?.root)
        }
    }
}

struct LibraryPlayer: View {
    let playback: LibraryPlayback
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var player: AVPlayer?
    @State private var putting = false

    private var lib: LibraryModel { model.library }
    private var item: StoredVideo {
        let base = playback.items[min(index, playback.items.count - 1)]
        return lib.items.first { $0.path == base.path } ?? base
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let player {
                    PlayerView(player: player)
                } else if lib.isDemo {
                    Demo.placeholder(for: item.path)
                } else if !lib.connected {
                    VStack(spacing: 10) {
                        LibraryThumb(item: item).frame(width: 240, height: 240).clipShape(RoundedRectangle(cornerRadius: 12))
                        Text("Plug in \(lib.source?.name ?? "the drive") to watch this video.").foregroundStyle(.white.opacity(0.8))
                    }
                } else {
                    Text("This video isn't on the drive any more.").foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(minWidth: 880, minHeight: 495)
            VStack(spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Fmt.day.string(from: item.date)).font(.headline)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if playback.items.count > 1 {
                        Text("\(index + 1) of \(playback.items.count)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 22) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .disabled(index == 0)
                    Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 22, height: 22) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(index >= playback.items.count - 1)
                    Spacer()
                    Button { lib.toggleFavorite(item) } label: {
                        Label(item.favorite ? "Favourite" : "Add to favourites", systemImage: item.favorite ? "heart.fill" : "heart")
                    }
                    .keyboardShortcut("f", modifiers: [])
                    .disabled(!lib.connected)
                    if let url = lib.url(for: item), lib.connected {
                        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    }
                    Button { lib.showInFinder(item) } label: { Label("Show in Finder", systemImage: "folder") }
                        .disabled(!lib.connected)
                    Button {
                        putting = true
                        Task { await lib.putBack(item); putting = false }
                    } label: { Label("Put back in Photos", systemImage: "photo.badge.plus") }
                        .disabled(!lib.connected || putting)
                        .help("Adds this video to Photos again, with its date, place and albums. The drive keeps its copy.")
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .controlSize(.large)
            }
            .padding(16)
        }
        .background(.background)
        .overlay(alignment: .top) { NoticeBar().padding(.top, 12) }
        .onAppear { index = playback.start; load() }
        .onChange(of: index) { _, _ in load() }
        .onDisappear { player?.pause() }
    }

    private var detail: String {
        var parts = [Fmt.duration(item.duration), Fmt.bytes(item.bytes)]
        if lib.people.count > 1 { parts.append(item.people.joined(separator: ", ")) }
        if !item.albums.isEmpty { parts.append(item.albums.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private func step(_ d: Int) { index = max(0, min(playback.items.count - 1, index + d)) }

    private func load() {
        player?.pause()
        player = nil
        guard !lib.isDemo, let url = lib.url(for: item), FileManager.default.fileExists(atPath: url.path) else { return }
        let p = AVPlayer(url: url)
        player = p
        p.play()
    }
}

/// Videos close together share one pin, so a thousand clips from home don't bury the map.
struct PlaceCluster: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let items: [StoredVideo]

    static func make(_ located: [StoredVideo]) -> (clusters: [PlaceCluster], region: MKCoordinateRegion?) {
        let coords = located.compactMap(\.coordinate)
        guard let minLat = coords.map(\.latitude).min(), let maxLat = coords.map(\.latitude).max(),
              let minLon = coords.map(\.longitude).min(), let maxLon = coords.map(\.longitude).max() else { return ([], nil) }
        let span = max(maxLat - minLat, maxLon - minLon)
        let cell = max(span / 14, 0.004)
        let groups = Dictionary(grouping: located) { i -> String in
            let c = i.coordinate!
            return "\(Int((c.latitude / cell).rounded(.down)))/\(Int((c.longitude / cell).rounded(.down)))"
        }
        let clusters = groups.map { key, list -> PlaceCluster in
            let lat = list.compactMap { $0.coordinate?.latitude }.reduce(0, +) / Double(list.count)
            let lon = list.compactMap { $0.coordinate?.longitude }.reduce(0, +) / Double(list.count)
            return PlaceCluster(id: key, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), items: list.sorted { $0.date > $1.date })
        }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.4, 0.05), longitudeDelta: max((maxLon - minLon) * 1.4, 0.05)))
        return (clusters, region)
    }
}

struct PlacesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        let located = lib.visible.filter { $0.coordinate != nil }
        let made = PlaceCluster.make(located)
        ZStack(alignment: .topLeading) {
            Map(initialPosition: made.region.map { .region($0) } ?? .automatic) {
                ForEach(made.clusters) { cluster in
                    Annotation("", coordinate: cluster.coordinate) {
                        Button { lib.play(cluster.items[0], in: cluster.items) } label: {
                            LibraryThumb(item: cluster.items[0])
                                .scaledToFill()
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white, lineWidth: 2))
                                .overlay(alignment: .topTrailing) {
                                    if cluster.items.count > 1 {
                                        Text("\(cluster.items.count)")
                                            .font(.caption2.weight(.bold))
                                            .monospacedDigit()
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Brand.accent, in: Capsule())
                                            .offset(x: 8, y: -8)
                                    }
                                }
                                .shadow(radius: 3)
                        }
                        .buttonStyle(.plain)
                        .help(cluster.items.count > 1 ? "\(Fmt.videos(cluster.items.count)) here" : Fmt.day.string(from: cluster.items[0].date))
                    }
                }
            }
            .id(lib.libraryID + lib.title + lib.search)
            VStack(alignment: .leading, spacing: 2) {
                Text("Places").font(.title2.weight(.bold))
                Text(located.isEmpty ? "No videos with a place yet." : "\(Fmt.videos(located.count)) with a place. Click a picture to watch them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(18)
        }
    }
}

struct CheckView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.library
        let check = lib.check
        FlowScaffold(step: nil, title: "Check drive",
                     subtitle: "Reads every video back from \(lib.source?.name ?? "the drive") and compares it with the fingerprint taken when it was copied. Drives can fail slowly; this finds it early.") {
            VStack(alignment: .leading, spacing: 16) {
                if check.running || check.finishedAt != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(check.done)").font(.system(size: 54, weight: .semibold)).monospacedDigit()
                        Text("of \(Fmt.videos(check.total)) checked").font(.title3).foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(check.done), total: Double(max(check.total, 1)))
                        .tint(check.problems.isEmpty ? .green : .orange)
                }
                if check.finishedAt != nil && !check.running {
                    if check.problems.isEmpty {
                        Label(check.done == check.total ? "Every video is intact." : "No problems so far. The check was stopped.", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .font(.headline)
                    }
                }
                if !check.problems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(check.problems.count) \(check.problems.count == 1 ? "problem" : "problems")").font(.headline).foregroundStyle(.orange)
                        ForEach(Array(check.problems.prefix(20).enumerated()), id: \.offset) { _, p in
                            HStack { Text(p.name).lineLimit(1); Spacer(); Text(p.issue).foregroundStyle(.secondary) }.font(.callout)
                        }
                        Text("Copy these videos from the mirror, or from Photos if they're still there.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                if !lib.connected {
                    Label("Plug in \(lib.source?.name ?? "the drive") to check it.", systemImage: "externaldrive.badge.questionmark")
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Spacer()
            if check.running {
                Button("Stop") { check.cancelled = true }
            } else {
                Button { lib.runCheck() } label: { Text("Check all \(Fmt.videos(lib.items.count))").frame(minWidth: 160) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!lib.connected || lib.items.isEmpty)
            }
        }
    }
}

struct MirrorView: View {
    @Environment(AppModel.self) private var model

    static func status(info: LibraryInfo?, count: Int) -> String {
        guard let info, let at = info.mirroredAt else { return "Not set up" }
        let behind = count - (info.mirroredCount ?? 0)
        if behind > 0 { return "\(Fmt.videos(behind)) not mirrored yet" }
        return "Up to date · \(Fmt.shortDay.string(from: at))"
    }

    static func summary(info: LibraryInfo?, count: Int) -> String {
        guard let info, let at = info.mirroredAt else { return "No mirror yet. Your videos exist on one drive only." }
        let behind = count - (info.mirroredCount ?? 0)
        let last = "Last mirrored to \(info.mirrorName ?? "a drive") on \(Fmt.shortDay.string(from: at))."
        return behind > 0 ? "\(last) \(Fmt.videos(behind)) added since then are on one drive only." : "\(last) Up to date."
    }

    static func behind(info: LibraryInfo?, count: Int) -> Bool {
        guard let info, info.mirroredAt != nil else { return true }
        return count > (info.mirroredCount ?? 0)
    }

    var body: some View {
        let lib = model.library
        let job = lib.mirror
        let info = lib.source?.info
        FlowScaffold(step: nil, title: "Mirror",
                     subtitle: "A second drive with the same videos. If one drive fails, the other still has everything. Keep it in another place if you can.") {
            VStack(alignment: .leading, spacing: 16) {
                Label(MirrorView.summary(info: info, count: lib.items.count),
                      systemImage: MirrorView.behind(info: info, count: lib.items.count) ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .foregroundStyle(MirrorView.behind(info: info, count: lib.items.count) ? .orange : .green)
                if job.running || job.finishedAt != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(job.running ? "Mirroring to \(job.target)…" : "Mirrored to \(job.target)").font(.headline)
                        ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                        Text("\(job.done) of \(Fmt.videos(job.total)) · \(job.copied) copied and checked, the rest were already there")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        ForEach(Array(job.problems.prefix(10).enumerated()), id: \.offset) { _, p in
                            HStack { Text(p.name).lineLimit(1); Spacer(); Text(p.issue).foregroundStyle(.orange) }.font(.callout)
                        }
                    }
                }
                if lib.source?.isMirror == true {
                    Label("This is the mirror. Mirror from the main drive.", systemImage: "info.circle").foregroundStyle(.secondary)
                } else if !lib.connected {
                    Label("Plug in \(lib.source?.name ?? "the drive") to mirror it.", systemImage: "externaldrive.badge.questionmark").foregroundStyle(.secondary)
                } else {
                    Text("Mirror to").font(.headline)
                    if lib.drives.isEmpty {
                        Text("Plug in a second drive. It appears here.").foregroundStyle(.secondary)
                    }
                    ForEach(lib.drives) { d in
                        HStack {
                            Image(systemName: "externaldrive.fill").foregroundStyle(Brand.accent)
                            VStack(alignment: .leading) {
                                Text(d.name).font(.headline)
                                Text("\(Fmt.bytes(d.free)) free").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Mirror to \(d.name)") { lib.runMirror(to: d) }
                                .disabled(job.running)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                    }
                }
            }
        } footer: {
            Spacer()
            if job.running { Button("Stop after this video") { job.cancelled = true } }
        }
        .onAppear { lib.refreshDrives() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in lib.refreshDrives() }
    }
}
