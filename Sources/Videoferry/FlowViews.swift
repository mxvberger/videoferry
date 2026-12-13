import SwiftUI

/// Centered layout for the steps after browsing: header, content, footer bar.
struct FlowScaffold<Content: View, Footer: View>: View {
    let step: String?
    let title: String
    let subtitle: String?
    var centered = false
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
            ScrollView {
                VStack(alignment: centered ? .center : .leading, spacing: 28) {
                    VStack(alignment: centered ? .center : .leading, spacing: 8) {
                        if let step {
                            Text(step.uppercased())
                                .font(.caption.weight(.semibold))
                                .tracking(1.2)
                                .foregroundStyle(.secondary)
                        }
                        Text(title)
                            .font(.system(size: 34, weight: .bold))
                            .multilineTextAlignment(centered ? .center : .leading)
                        if let subtitle {
                            Text(subtitle)
                                .font(.title3)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(centered ? .center : .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content
                }
                .frame(maxWidth: 680, alignment: centered ? .center : .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 40)
                .padding(.vertical, 48)
                .frame(minHeight: geo.size.height * 0.86)
            }
            }
            Divider()
            HStack(spacing: 12) { footer }
                .controlSize(.large)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 40)
                .padding(.vertical, 16)
                .background(.bar)
        }
    }
}

struct AccessView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            VStack(spacing: 10) {
                Text("Move videos from Photos to a drive")
                    .font(.system(size: 30, weight: .bold))
                Text("videoferry copies your videos to a drive, checks every copy, and only then frees up the space in Photos.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            if model.accessDenied {
                VStack(spacing: 12) {
                    Text("videoferry has no access to Photos. Turn it on in System Settings, under Privacy & Security › Photos.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            } else {
                Button { Task { await model.requestAccess() } } label: {
                    Text("Allow access to Photos").frame(minWidth: 200)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                Text("macOS asks you once. videoferry never removes anything without asking you first.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Only watch videos on a drive") { model.mode = .library }
                    .buttonStyle(.link)
                    .padding(.top, 4)
            }
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LoadingView: View {
    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Reading your Photos library…")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DestinationView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        FlowScaffold(step: "Step 2 of 4",
                     title: "Where should the videos go?",
                     subtitle: "Plug in your drive. It appears here.") {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(model.volumes) { DestinationCard(dest: $0) }
                    if let d = model.destination, !d.isVolume { DestinationCard(dest: d) }
                    Button { model.chooseFolder() } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 26, weight: .regular))
                                .foregroundStyle(.secondary)
                            Text("Choose a folder…").font(.headline)
                            Text("Any folder on any drive").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(.tertiary))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if model.volumes.isEmpty && model.destination == nil {
                    Label("No drive found. Connect one, or choose a folder.", systemImage: "externaldrive.badge.questionmark")
                        .foregroundStyle(.secondary)
                }
                if let problem = model.fitProblem, model.destination != nil {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if let d = model.destination {
                    Label("Needs \(Fmt.bytes(model.neededBytes)). \(d.name) has \(Fmt.bytes(d.free)) free.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                if model.destination != nil { LibraryChoice().padding(.top, 6) }
            }
        } footer: {
            Button("Back") { model.stage = .browse }
            Spacer()
            Button { model.startTransfer() } label: {
                Text("Copy \(Fmt.videos(model.selectedCount))").frame(minWidth: 140)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(model.fitProblem != nil || model.libraryProblem != nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.didMountNotification, object: nil)) { _ in model.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in model.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in model.refreshVolumes() }
    }
}

/// Whose videos these are, and so how the folders on the drive look.
struct LibraryChoice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        VStack(alignment: .leading, spacing: 14) {
            switch model.libraryState {
            case .empty, .legacy:
                let legacy = model.libraryState == .legacy
                Text(legacy ? "Library" : "New library").font(.headline)
                if legacy {
                    Text("This drive already has videos from an earlier videoferry.")
                        .foregroundStyle(.secondary)
                }
                Picker("Who is this library for?", selection: $m.newMode) {
                    Text("One person").tag(LibraryInfo.Mode.single)
                    Text("Several people, each with their own folder").tag(LibraryInfo.Mode.family)
                }
                .pickerStyle(.radioGroup)
                nameField("Whose videos are these?", text: $m.personName)
                if legacy && model.newMode == .family {
                    nameField("Whose are the videos already on it?", text: $m.legacyOwner)
                }
            case .library(let info) where info.mode == .single:
                let owner = info.people.first ?? ""
                Text("Library of \(owner)").font(.headline)
                Picker("Whose videos are these?", selection: Binding(
                    get: { model.trimmedPerson == owner ? owner : "" },
                    set: { new in
                        if new == owner {
                            if model.trimmedPerson != owner { model.otherName = model.personName }
                            model.personName = owner
                        } else {
                            model.personName = model.otherName == owner ? "" : model.otherName
                        }
                    })) {
                    Text("\(owner)'s").tag(owner)
                    Text("Someone else's").tag("")
                }
                .pickerStyle(.radioGroup)
                if model.trimmedPerson != owner { nameField("Name", text: $m.personName) }
            case .library(let info):
                Text("Library of \(info.people.formatted(.list(type: .and)))").font(.headline)
                Picker("Whose videos are these?", selection: Binding(
                    get: { info.people.contains(model.trimmedPerson) ? model.trimmedPerson : "" },
                    set: { new in
                        if new.isEmpty {
                            model.personName = info.people.contains(model.otherName) ? "" : model.otherName
                        } else {
                            if !info.people.contains(model.trimmedPerson) { model.otherName = model.personName }
                            model.personName = new
                        }
                    })) {
                    ForEach(info.people, id: \.self) { Text($0).tag($0) }
                    Text("Someone new").tag("")
                }
                .pickerStyle(.radioGroup)
                if !info.people.contains(model.trimmedPerson) { nameField("Name", text: $m.personName) }
            }
            Label(model.plannedPath, systemImage: "folder")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let note = model.planNote {
                Label(note, systemImage: "arrow.turn.down.right")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let problem = model.libraryProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func nameField(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: 12) {
            Text(label)
            TextField("Name", text: text)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
        }
    }
}

/// Small thumbnails of the videos marked for deletion, so nobody deletes blind.
struct DeleteStrip: View {
    let items: [VideoItem]
    var side: CGFloat = 92

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: side, maximum: side + 30), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { Thumbnail(item: item).scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.red.opacity(0.7), lineWidth: 1.5))
                    Text(Fmt.shortDay.string(from: item.date))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct DestinationCard: View {
    @Environment(AppModel.self) private var model
    let dest: Destination

    var body: some View {
        let on = model.destination?.id == dest.id
        Button { model.destination = dest } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: dest.isVolume ? "externaldrive.fill" : "folder.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(on ? Brand.accent : Color.secondary)
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(on ? Brand.accent : Color.secondary.opacity(0.5))
                }
                Text(dest.name).font(.headline).lineLimit(1)
                VStack(alignment: .leading, spacing: 6) {
                    if dest.capacity > 0 {
                        ProgressView(value: Double(dest.capacity - dest.free), total: Double(dest.capacity))
                            .progressViewStyle(.linear)
                            .tint(on ? Brand.accent : Color.secondary)
                    }
                    Text("\(Fmt.bytes(dest.free)) free\(dest.capacity > 0 ? " of \(Fmt.bytes(dest.capacity))" : "")")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Brand.accent.opacity(0.08) : Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Brand.accent : Color.primary.opacity(0.1), lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TransferView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let job = model.job
        let verifying = job.phase != .copying
        let count = verifying ? job.verified : job.done
        let fraction = job.total == 0 ? 0 : verifying ? Double(job.verified) / Double(job.total)
            : Double(job.bytesDone) / Double(max(job.bytesTotal, 1))
        FlowScaffold(step: "Step 3 of 4",
                     title: verifying ? "Checking every copy" : "Copying to \(model.destination?.name ?? "your drive")",
                     subtitle: verifying ? "Reading each file back from the drive and comparing it with the original."
                                         : "Videos that are only in iCloud are downloaded on the way.") {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(count)")
                        .font(.system(size: 64, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("of \(Fmt.videos(job.total))")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: min(max(fraction, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(verifying ? .green : Brand.accent)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    HStack {
                        Text(verifying ? "Comparing fingerprints" : (job.paused ? "Paused" : job.current))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(verifying ? "" : rate(job))
                            .monospacedDigit()
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                Label("Nothing leaves Photos until every copy is checked and you confirm.", systemImage: "checkmark.shield")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
        } footer: {
            if !verifying {
                Button(job.paused ? "Resume" : "Pause") { job.paused.toggle() }
                Spacer()
                Button("Stop after this video") { job.cancelled = true }
                    .disabled(job.cancelled)
            } else {
                Spacer()
            }
        }
    }

    private func rate(_ job: TransferJob) -> String {
        let elapsed = Date().timeIntervalSince(job.startedAt)
        guard elapsed > 2, job.bytesDone > 0 else { return Fmt.bytes(job.bytesTotal) }
        let perSecond = Double(job.bytesDone) / elapsed
        let left = Double(job.bytesTotal - job.bytesDone) / max(perSecond, 1)
        let minutes = Int((left / 60).rounded(.up))
        let eta = left < 60 ? "under a minute left" : "about \(minutes) min left"
        return "\(Fmt.bytes(Int64(perSecond)))/s · \(eta)"
    }
}

struct ResultView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false

    var body: some View {
        let job = model.job
        let name = model.destination?.name ?? "your drive"
        let allGood = job.failed.isEmpty && job.passed.count == job.total
        let removing = job.passed.count + job.deletes.count
        FlowScaffold(step: "Step 4 of 4",
                     title: allGood ? "\(Fmt.videos(job.passed.count)) are safe on \(name)"
                                    : "\(job.passed.count) of \(Fmt.videos(job.total)) are safe on \(name)",
                     subtitle: "Every copy was read back from the drive and matches the original, bit for bit.") {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: allGood ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(allGood ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Fmt.bytes(job.passedBytes)) copied and verified").font(.headline)
                        Button("Show in Finder") { model.showInFinder() }
                            .buttonStyle(.link)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))

                if !job.failed.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(Fmt.videos(job.failed.count)) didn't pass. They stay in Photos.")
                            .font(.headline)
                        ForEach(job.failed.prefix(8)) { r in
                            HStack(alignment: .firstTextBaseline) {
                                Text(r.item.filename).lineLimit(1)
                                Spacer()
                                Text(r.note).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .font(.callout)
                        }
                    }
                }
                if !job.deletes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Also \(Fmt.videos(job.deletes.count)) to delete without a copy · \(Fmt.bytes(job.deleteBytes))")
                            .font(.headline)
                        DeleteStrip(items: job.deletes, side: 72)
                    }
                }
                if let error = model.removeError {
                    Label(error, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
        } footer: {
            Button("Keep all in Photos") { model.keepAll() }
            Spacer()
            Button(role: .destructive) { confirm = true } label: {
                Text("Remove from Photos…").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(removing == 0)
        }
        .alert("Remove \(Fmt.videos(removing)) from Photos?", isPresented: $confirm) {
            Button("Remove", role: .destructive) { Task { await model.removeVerified() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removeMessage(job, name))
        }
    }
}

@MainActor private func removeMessage(_ job: TransferJob, _ name: String) -> String {
    var lines: [String] = []
    if !job.passed.isEmpty { lines.append("\(Fmt.videos(job.passed.count)) have a checked copy on \(name).") }
    if !job.deletes.isEmpty { lines.append("\(Fmt.videos(job.deletes.count)) are deleted without a copy.") }
    lines.append("This frees about \(Fmt.bytes(job.passedBytes + job.deleteBytes)) in iCloud, on all your devices. Everything stays in Recently Deleted for 30 days.")
    return lines.joined(separator: " ")
}

struct ConfirmDeleteView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false

    var body: some View {
        let items = model.deleteItems
        FlowScaffold(step: nil,
                     title: "Delete \(Fmt.videos(items.count)) without a copy?",
                     subtitle: "Nothing is copied to a drive. They go to Recently Deleted in Photos and are gone for good after 30 days.") {
            VStack(alignment: .leading, spacing: 16) {
                DeleteStrip(items: items)
                Text("\(Fmt.bytes(model.deleteBytes)) freed in iCloud, on all your devices.")
                    .foregroundStyle(.secondary)
                if let error = model.removeError {
                    Label(error, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
        } footer: {
            Button("Back") { model.stage = .browse }
            Spacer()
            Button(role: .destructive) { confirm = true } label: {
                Text("Delete from Photos…").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(items.isEmpty)
        }
        .alert("Delete \(Fmt.videos(items.count)) from Photos?", isPresented: $confirm) {
            Button("Delete", role: .destructive) { Task { await model.deleteMarked() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("There is no copy on a drive. They stay in Recently Deleted for 30 days.")
        }
    }
}

struct DoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let name = model.destination?.name ?? "your drive"
        let moved = model.movedCount, deleted = model.deletedCount
        let title: String = {
            guard model.removed else { return "Your videos are on \(name)" }
            if moved > 0 && deleted > 0 { return "\(moved) moved to \(name), \(deleted) deleted" }
            if moved > 0 { return "\(Fmt.videos(moved)) moved to \(name)" }
            return "\(Fmt.videos(deleted)) deleted"
        }()
        FlowScaffold(step: nil,
                     title: title,
                     subtitle: model.removed
                        ? "About \(Fmt.bytes(model.movedBytes + model.deletedBytes)) frees up when Recently Deleted is emptied, or by itself after 30 days."
                        : "They also stay in Photos. Open videoferry again any time to free up the space.",
                     centered: true) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.green)
                .padding(.top, 8)
        } footer: {
            if !model.job.records.isEmpty {
                Button("Show in Finder") { model.showInFinder() }
                Button("See them in the library") { model.openLibrary() }
            }
            Spacer()
            Button { model.startOver() } label: { Text("Back to my videos").frame(minWidth: 150) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}
