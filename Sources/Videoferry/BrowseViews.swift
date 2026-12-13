import AVKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        Group {
            if model.mode == .library {
                LibraryView()
            } else {
            switch model.stage {
            case .access: AccessView()
            case .loading: LoadingView()
            case .browse: BrowseView()
            case .destination: DestinationView()
            case .transfer: TransferView()
            case .result: ResultView()
            case .confirmDelete: ConfirmDeleteView()
            case .done: DoneView()
            }
            }
        }
        .tint(Brand.accent)
        .animation(.smooth(duration: 0.28), value: model.stage)
        .animation(.smooth(duration: 0.2), value: model.mode)
        .sheet(item: $m.review) { ReviewSheet(session: $0) }
    }
}

// MARK: - Browse

struct BrowseView: View {
    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 270, ideal: 300, max: 360)
        } detail: {
            ShelfDetail()
                .safeAreaInset(edge: .bottom, spacing: 0) { SelectionBar() }
        }
        .toolbar(removing: .sidebarToggle)
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        List(selection: $m.focus) {
            if !model.suggestions.isEmpty {
                Section("Suggestions") {
                    ForEach(model.suggestions) { SuggestionRow(shelf: $0).tag($0.id) }
                }
            }
            if model.sortBySize {
                Section("Largest first") {
                    ForEach(model.sortedMonths) { MonthRow(month: $0, showYear: true).tag($0.id) }
                }
            } else {
                ForEach(model.years, id: \.self) { year in
                    Section(String(year)) {
                        ForEach(model.months.filter { $0.year == year }) { MonthRow(month: $0, showYear: false).tag($0.id) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) { SidebarHeader() }
    }
}

struct SidebarHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        let freeing = model.selectedBytes + model.deleteBytes
        VStack(alignment: .leading, spacing: 12) {
            ModeSwitch()
            VStack(alignment: .leading, spacing: 2) {
                Text("Videos in your library")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(Fmt.bytes(model.totalBytes))
                    .font(.system(size: 34, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            StorageBar(total: model.totalBytes, part: freeing)
            HStack {
                Text(Fmt.videos(model.totalCount))
                Spacer()
                if freeing > 0 {
                    Text("\(Fmt.bytes(freeing)) to free up").foregroundStyle(Brand.accent)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            Picker("Sort", selection: $m.sortBySize) {
                Text("By date").tag(false)
                Text("By size").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }
}

struct StorageBar: View {
    let total: Int64
    let part: Int64

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Brand.accent.gradient)
                    .frame(width: total > 0 ? max(part > 0 ? 6 : 0, geo.size.width * CGFloat(Double(part) / Double(total))) : 0)
            }
        }
        .frame(height: 6)
        .animation(.smooth(duration: 0.3), value: part)
    }
}

struct SuggestionRow: View {
    @Environment(AppModel.self) private var model
    let shelf: Shelf

    var body: some View {
        let marked = model.markedCount(shelf.items)
        HStack(spacing: 10) {
            Image(systemName: shelf.symbol ?? "sparkles")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Brand.accent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(shelf.title).font(.body.weight(.medium))
                Text("\(Fmt.videos(shelf.items.count)) · \(Fmt.bytes(shelf.bytes))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if marked > 0 { MarkedCount(count: marked) }
        }
        .padding(.vertical, 3)
    }
}

struct MarkedCount: View {
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "trash.fill").foregroundStyle(Color.red)
            Text("\(count)").foregroundStyle(Color.red)
        }
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
        .help("\(Fmt.videos(count)) to delete")
    }
}

/// Checkbox with a third, partly ticked state: empty, all (tick) or some (dash). A click on "some" ticks the whole month.
struct MonthCheck: View {
    let state: AppModel.MonthState
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: state == .all ? "checkmark.square.fill" : state == .some ? "minus.square.fill" : "square")
                .symbolRenderingMode(state == .none ? .monochrome : .palette)
                .foregroundStyle(state == .none ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white), AnyShapeStyle(Brand.accent))
                .font(.system(size: 17))
                .frame(width: 26, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            if ClickTest.active {
                GeometryReader { g in Color.clear.onAppear { ClickTest.frames["box:\(title)"] = g.frame(in: .global) } }
            }
        }
        .accessibilityLabel("Include \(title)")
        .accessibilityValue(state == .all ? "all videos" : state == .some ? "some videos" : "none")
    }
}

struct MonthRow: View {
    @Environment(AppModel.self) private var model
    let month: MonthGroup
    let showYear: Bool

    var body: some View {
        let state = model.state(of: month)
        let on = state != .none
        let marked = model.markedCount(month.items)
        HStack(spacing: 10) {
            MonthCheck(state: state, title: month.title) { model.toggleMonth(month.id) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(showYear ? month.title : month.monthName)
                        .font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    Text(Fmt.bytes(month.bytes))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule()
                                .fill(on ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.tertiary))
                                .frame(width: max(3, geo.size.width * CGFloat(Double(month.bytes) / Double(max(model.maxMonthBytes, 1)))))
                        }
                    }
                    .frame(height: 3)
                    if marked > 0 { MarkedCount(count: marked) }
                    Text(state == .some ? "\(model.pickedCount(in: month)) of \(model.movable(month.items).count)" : "\(month.items.count)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(state == .some ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.tertiary))
                        .frame(minWidth: 24, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct ShelfDetail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let shelf = model.focusedShelf {
            let state = model.state(of: shelf.items)
            let marked = model.markedCount(shelf.items)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(shelf.title)
                                .font(.system(size: 30, weight: .bold))
                            HStack(spacing: 6) {
                                Text("\(Fmt.videos(shelf.items.count)) · \(Fmt.bytes(shelf.bytes))")
                                if shelf.cloudOnly > 0 {
                                    Text("·")
                                    Label("\(shelf.cloudOnly) in iCloud only", systemImage: "icloud")
                                        .labelStyle(.titleAndIcon)
                                }
                                if state == .some {
                                    Text("·")
                                    Text("\(model.pickedCount(shelf.items)) of \(model.movable(shelf.items).count) selected")
                                        .foregroundStyle(Brand.accent)
                                }
                                if marked > 0 {
                                    Text("·")
                                    Text("\(marked) to delete").foregroundStyle(.red)
                                }
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { model.startReview(shelf) } label: {
                            Label("Review", systemImage: "play.rectangle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .help("Watch them one by one and decide: keep, move or delete")
                        switch state {
                        case .all:
                            Button { model.toggleAll(shelf.items) } label: {
                                Label("Selected", systemImage: "checkmark.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        case .some:
                            Button { model.toggleAll(shelf.items) } label: {
                                Label("Select all \(model.movable(shelf.items).count)", systemImage: "checkmark.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        case .none:
                            Button { model.toggleAll(shelf.items) } label: {
                                Label(shelf.isMonth ? "Select month" : "Select all", systemImage: "plus.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(model.movable(shelf.items).isEmpty)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if let note = shelf.note {
                            Text(note).font(.callout.weight(.medium))
                        }
                        Text("Circle: move to the drive. Trash: delete without a copy. Click a video to watch it.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 10)], spacing: 10) {
                        ForEach(shelf.items) { item in
                            let on = model.picked.contains(item.id)
                            let gone = model.marked.contains(item.id)
                            ThumbCell(item: item, selected: on, marked: gone, dimmed: state == .some && !on && !gone,
                                      onOpen: { model.startReview(shelf, at: item) },
                                      onToggle: { model.toggleVideo(item.id) },
                                      onDelete: { model.toggleDelete(item) })
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 34)
                .padding(.bottom, 24)
            }
            .background(.background)
        } else {
            ContentUnavailableView("No videos", systemImage: "video.slash",
                                   description: Text("Your Photos library has no videos to move."))
        }
    }
}

struct ThumbCell: View {
    let item: VideoItem
    let selected: Bool
    var marked = false
    var dimmed = false
    var onOpen: () -> Void = {}
    var onToggle: () -> Void = {}
    var onDelete: () -> Void = {}
    @State private var hover = false

    var body: some View {
        // Sibling buttons: the circle moves, the trash deletes, the rest of the picture plays.
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) { picture }
                .buttonStyle(.plain)
            Button(action: onToggle) { circle }
                .buttonStyle(.plain)
                .help(selected ? "Don't move this video" : "Move this video to the drive")
        }
        .overlay(alignment: .bottomLeading) {
            if marked || (hover && !item.isFavorite) {
                Button(action: onDelete) { trash }
                    .buttonStyle(.plain)
                    .help(marked ? "Don't delete" : "Delete without a copy")
            }
        }
        .scaleEffect(hover ? 1.02 : 1)
        .shadow(color: .black.opacity(hover ? 0.18 : 0), radius: 10, y: 4)
        .animation(.smooth(duration: 0.18), value: hover)
        .animation(.smooth(duration: 0.18), value: marked)
        .onHover { hover = $0 }
        .background {
            if ClickTest.active {
                GeometryReader { g in Color.clear.onAppear { ClickTest.frames["thumb:\(item.id)"] = g.frame(in: .global) } }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video, \(Fmt.duration(item.duration)), \(Fmt.day.string(from: item.date)), \(marked ? "to delete" : selected ? "to move" : "stays in Photos")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { onOpen() }
        .accessibilityAction(named: selected ? "Don't move" : "Move", onToggle)
        .accessibilityAction(named: marked ? "Don't delete" : "Delete", onDelete)
    }

    private var picture: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { Thumbnail(item: item).scaledToFill() }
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
                HStack(spacing: 5) {
                    if item.isFavorite { Image(systemName: "heart.fill") }
                    if !item.isLocal { Image(systemName: "icloud.fill") }
                }
                .font(.caption)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 2)
                .padding(8)
            }
            .opacity(marked && !hover ? 0.45 : dimmed && !hover ? 0.55 : 1)
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(marked ? Color.red : selected ? Brand.accent : Color.primary.opacity(0.06), lineWidth: marked || selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var circle: some View {
        ZStack {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Brand.accent)
            } else {
                Image(systemName: "circle")
                    .foregroundStyle(.white)
                    .background(Circle().fill(.black.opacity(0.22)))
                    .shadow(color: .black.opacity(0.45), radius: 2)
            }
        }
        .font(.system(size: 20))
        .frame(width: 38, height: 38)
        .contentShape(Rectangle())
    }

    private var trash: some View {
        Group {
            if marked {
                Label("Delete", systemImage: "trash.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.red, in: Capsule())
            } else {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(.black.opacity(0.55), in: Circle())
            }
        }
        .padding(7)
        .contentShape(Rectangle())
    }
}

struct Thumbnail: View {
    let item: VideoItem
    @Environment(AppModel.self) private var model
    @State private var image: NSImage?
    @State private var request: Int32?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable()
            } else {
                Demo.placeholder(for: item.id)
            }
        }
        .onAppear {
            guard !model.isDemo, image == nil else { return }
            request = LibraryService.shared.thumbnail(item.id, side: 440) { image = $0 ?? image }
        }
        .onDisappear {
            if let r = request { LibraryService.shared.cancel(r) }
        }
    }
}

struct SelectionBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let moves = model.selectedCount, deletes = model.deleteCount
        let nothing = moves == 0 && deletes == 0
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(nothing ? "Nothing selected yet" : headline(moves, deletes))
                    .font(.headline)
                Text(nothing ? "Tick whole months or single videos. The trash deletes without a copy." : detail(moves, deletes))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            Button { model.continueFromBrowse() } label: {
                Text("Continue").frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(nothing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
    }

    private func headline(_ moves: Int, _ deletes: Int) -> String {
        [moves > 0 ? "\(Fmt.videos(moves)) to move" : nil, deletes > 0 ? "\(deletes) to delete" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func detail(_ moves: Int, _ deletes: Int) -> String {
        var parts: [String] = []
        if moves > 0 {
            let n = model.selectedMonths.count
            parts.append("\(n) \(n == 1 ? "month" : "months") · \(Fmt.bytes(model.selectedBytes)) to the drive")
        }
        if deletes > 0 { parts.append("\(Fmt.bytes(model.deleteBytes)) deleted without a copy") }
        return parts.joined(separator: " · ")
    }
}

/// The native macOS player (AVPlayerView). SwiftUI's VideoPlayer crashes in SwiftPM-built apps.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
