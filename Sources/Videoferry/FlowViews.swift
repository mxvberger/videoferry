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
            }
        } footer: {
            Button("Back") { model.stage = .browse }
            Spacer()
            Button { model.startTransfer() } label: {
                Text("Copy \(Fmt.videos(model.selectedCount))").frame(minWidth: 140)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(model.fitProblem != nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.didMountNotification, object: nil)) { _ in model.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in model.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in model.refreshVolumes() }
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
                if let error = model.removeError {
                    Label(error, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
        } footer: {
            Button("Keep them in Photos") { model.keepAll() }
            Spacer()
            Button(role: .destructive) { confirm = true } label: {
                Text("Remove from Photos…").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(job.passed.isEmpty)
        }
        .alert("Remove \(Fmt.videos(job.passed.count)) from Photos?", isPresented: $confirm) {
            Button("Remove", role: .destructive) { Task { await model.removeVerified() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees about \(Fmt.bytes(job.passedBytes)) in iCloud, on all your devices. They stay in Recently Deleted for 30 days. Your checked copies stay on \(name).")
        }
    }
}

struct DoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let job = model.job
        let name = model.destination?.name ?? "your drive"
        FlowScaffold(step: nil,
                     title: model.removed ? "\(Fmt.videos(job.passed.count)) moved to \(name)" : "Your videos are on \(name)",
                     subtitle: model.removed
                        ? "About \(Fmt.bytes(job.passedBytes)) frees up when Recently Deleted is emptied, or by itself after 30 days."
                        : "They also stay in Photos. Open videoferry again any time to free up the space.",
                     centered: true) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.green)
                .padding(.top, 8)
        } footer: {
            Button("Show in Finder") { model.showInFinder() }
            Spacer()
            Button { model.startOver() } label: { Text("Move more videos").frame(minWidth: 150) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}
