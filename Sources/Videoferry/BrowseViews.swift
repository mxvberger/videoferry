import AVKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        Group {
            switch model.stage {
            case .access: AccessView()
            case .loading: LoadingView()
            case .browse: BrowseView()
            case .destination: DestinationView()
            case .transfer: TransferView()
            case .result: ResultView()
            case .done: DoneView()
            }
        }
        .tint(Brand.accent)
        .animation(.smooth(duration: 0.28), value: model.stage)
        .sheet(item: $m.preview) { PreviewSheet(item: $0) }
    }
}

// MARK: - Browse

struct BrowseView: View {
    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 270, ideal: 300, max: 360)
        } detail: {
            MonthDetail()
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
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Videos in your library")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(Fmt.bytes(model.totalBytes))
                    .font(.system(size: 34, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            StorageBar(total: model.totalBytes, part: model.selectedBytes)
            HStack {
                Text(Fmt.videos(model.totalCount))
                Spacer()
                if model.selectedCount > 0 {
                    Text("\(Fmt.bytes(model.selectedBytes)) selected").foregroundStyle(Brand.accent)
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

struct MonthRow: View {
    @Environment(AppModel.self) private var model
    let month: MonthGroup
    let showYear: Bool

    var body: some View {
        let state = model.state(of: month)
        let on = state != .none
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
                    Text(state == .some ? "\(model.pickedCount(in: month)) of \(month.items.count)" : "\(month.items.count)")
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

struct MonthDetail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let month = model.focusedMonth {
            let state = model.state(of: month)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(month.title)
                                .font(.system(size: 30, weight: .bold))
                            HStack(spacing: 6) {
                                Text("\(Fmt.videos(month.items.count)) · \(Fmt.bytes(month.bytes))")
                                if month.cloudOnly > 0 {
                                    Text("·")
                                    Label("\(month.cloudOnly) in iCloud only", systemImage: "icloud")
                                        .labelStyle(.titleAndIcon)
                                }
                                if state == .some {
                                    Text("·")
                                    Text("\(model.pickedCount(in: month)) of \(month.items.count) selected")
                                        .foregroundStyle(Brand.accent)
                                }
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        switch state {
                        case .all:
                            Button { model.toggleMonth(month.id) } label: {
                                Label("Selected", systemImage: "checkmark.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        case .some:
                            Button { model.toggleMonth(month.id) } label: {
                                Label("Select all \(month.items.count)", systemImage: "checkmark.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        case .none:
                            Button { model.toggleMonth(month.id) } label: {
                                Label("Select month", systemImage: "plus.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }
                    }
                    Text("Tick the circle on a video to add it or leave it out. Click a video to play it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 10)], spacing: 10) {
                        ForEach(month.items) { item in
                            let on = model.picked.contains(item.id)
                            ThumbCell(item: item, selected: on, dimmed: state == .some && !on,
                                      onOpen: { model.preview = item }, onToggle: { model.toggleVideo(item.id) })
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
    var dimmed = false
    var onOpen: () -> Void = {}
    var onToggle: () -> Void = {}
    @State private var hover = false

    var body: some View {
        // Two sibling buttons: the circle toggles, the rest of the picture plays.
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) { picture }
                .buttonStyle(.plain)
            Button(action: onToggle) { circle }
                .buttonStyle(.plain)
                .help(selected ? "Leave this video out" : "Add this video")
        }
        .scaleEffect(hover ? 1.02 : 1)
        .shadow(color: .black.opacity(hover ? 0.18 : 0), radius: 10, y: 4)
        .animation(.smooth(duration: 0.18), value: hover)
        .onHover { hover = $0 }
        .background {
            if ClickTest.active {
                GeometryReader { g in Color.clear.onAppear { ClickTest.frames["thumb:\(item.id)"] = g.frame(in: .global) } }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video, \(Fmt.duration(item.duration)), \(Fmt.day.string(from: item.date)), \(selected ? "selected" : "not selected")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { onOpen() }
        .accessibilityAction(named: selected ? "Leave out" : "Add", onToggle)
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
                if !item.isLocal {
                    Image(systemName: "icloud.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .padding(8)
                }
            }
            .opacity(dimmed && !hover ? 0.55 : 1)
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Brand.accent : Color.primary.opacity(0.06), lineWidth: selected ? 2 : 1)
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
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedCount == 0 ? "Nothing selected yet" : "\(Fmt.videos(model.selectedCount)) selected")
                    .font(.headline)
                Text(model.selectedCount == 0
                     ? "Tick whole months or single videos."
                     : "\(model.selectedMonths.count) \(model.selectedMonths.count == 1 ? "month" : "months") · \(Fmt.bytes(model.selectedBytes))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            Button { model.goToDestination() } label: {
                Text("Continue").frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.selectedCount == 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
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

struct PreviewSheet: View {
    let item: VideoItem
    var testPlayer: AVPlayer? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let player {
                    PlayerView(player: player)
                } else if model.isDemo {
                    Demo.placeholder(for: item.id)
                } else {
                    ProgressView().controlSize(.large).tint(.white)
                }
            }
            .frame(minWidth: 760, minHeight: 428)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.day.string(from: item.date)).font(.headline)
                    Text("\(Fmt.duration(item.duration)) · \(Fmt.bytes(item.bytes))\(item.isLocal ? "" : " · in iCloud")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Move this video", isOn: Binding(get: { model.picked.contains(item.id) },
                                                         set: { model.setVideo(item.id, $0) }))
                    .toggleStyle(.checkbox)
                    .controlSize(.large)
                    .padding(.trailing, 12)
                Button("Done") { dismiss() }
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .onAppear {
            if let testPlayer { player = testPlayer; return }
            guard !model.isDemo else { return }
            LibraryService.shared.playerItem(item.id) { playerItem in
                guard let playerItem else { return }
                let p = AVPlayer(playerItem: playerItem)
                player = p
                p.play()
            }
        }
        .onDisappear { player?.pause() }
    }
}
