import AVKit
import SwiftUI

/// Keep, move or delete, as three big buttons. Used in the review player.
struct DecisionBar: View {
    @Environment(AppModel.self) private var model
    let item: VideoItem
    var shortcuts = false
    var onDecide: () -> Void = {}

    var body: some View {
        let current = model.decision(item.id)
        HStack(spacing: 8) {
            choice(.keep, current, "Keep in Photos", "photo.on.rectangle", key: "k", color: .gray)
            choice(.move, current, "Move to drive", "externaldrive", key: "m", color: Brand.accent)
            choice(.delete, current, "Delete", "trash", key: "d", color: .red, disabled: item.isFavorite)
        }
    }

    private func choice(_ d: AppModel.Decision, _ current: AppModel.Decision, _ title: String, _ symbol: String,
                        key: Character, color: Color, disabled: Bool = false) -> some View {
        let on = current == d
        return Button {
            if model.decide(item, d) { onDecide() }
        } label: {
            Label(title, systemImage: on ? symbol + (d == .keep ? "" : ".fill") : symbol)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .foregroundStyle(on ? AnyShapeStyle(.white) : disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(color))
                .background(Capsule().fill(on ? color : Color.primary.opacity(0.06)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcuts ? KeyboardShortcut(KeyEquivalent(key), modifiers: []) : nil)
        .disabled(disabled)
        .help(disabled ? "A favourite in Photos. It can't be deleted without a copy." : shortcuts ? "\(title) (\(String(key).uppercased()))" : title)
    }
}

/// Watch videos one by one and decide for each. Opens on a click on any video, or with Review for a whole month.
struct ReviewSheet: View {
    let session: ReviewSession
    var testPlayer: AVPlayer? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var player: AVPlayer?
    @State private var atEnd = false

    private var item: VideoItem { session.items[min(index, session.items.count - 1)] }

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
                if atEnd { endCard }
            }
            .frame(minWidth: 880, minHeight: 495)
            VStack(spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(Fmt.day.string(from: item.date)).font(.headline)
                            if item.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                        }
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(session.items.count == 1 ? session.title : "\(session.title) · \(index + 1) of \(session.items.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 22) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .disabled(index == 0)
                        .help("Previous video (←)")
                    Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 22, height: 22) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(index >= session.items.count - 1)
                        .help("Next video (→)")
                    Spacer()
                    DecisionBar(item: item, shortcuts: true) { advance() }
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                .controlSize(.large)
                Text("Keys: K keep · M move · D delete · ← → previous and next")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
        }
        .background(.background)
        .onAppear {
            index = session.start
            load()
        }
        .onChange(of: index) { _, _ in load() }
        .onDisappear { player?.pause() }
    }

    private var detail: String {
        var parts = [Fmt.duration(item.duration), Fmt.bytes(item.bytes)]
        if !item.isLocal { parts.append("in iCloud") }
        if !item.albums.isEmpty { parts.append(item.albums.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private var endCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text("That was the last one").font(.title2.weight(.semibold)).foregroundStyle(.white)
            Text(summary).foregroundStyle(.white.opacity(0.75))
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 6)
        }
        .padding(28)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var summary: String {
        let move = session.items.filter { model.decision($0.id) == .move }.count
        let delete = session.items.filter { model.decision($0.id) == .delete }.count
        return "\(move) to move · \(delete) to delete · \(session.items.count - move - delete) stay in Photos"
    }

    private func step(_ delta: Int) {
        atEnd = false
        index = max(0, min(session.items.count - 1, index + delta))
    }

    /// After a decision: on to the next video, or the end card after the last one.
    private func advance() {
        guard session.items.count > 1 else { return }
        if index + 1 < session.items.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { step(1) }
        } else {
            atEnd = true
        }
    }

    private func load() {
        player?.pause()
        if let testPlayer { player = testPlayer; return }
        player = nil
        guard !model.isDemo else { return }
        let id = item.id
        LibraryService.shared.playerItem(id) { playerItem in
            guard let playerItem, id == item.id else { return }
            let p = AVPlayer(playerItem: playerItem)
            player = p
            p.play()
        }
    }
}
