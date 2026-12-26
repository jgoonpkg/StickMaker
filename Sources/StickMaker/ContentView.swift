import StickCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var model: StickModel
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("theme") private var theme = Theme.indigo
    @State private var isChoosingImage = false
    @State private var isConfirming = false
    @FocusState private var isHashFocused: Bool
    @Namespace private var glass

    var body: some View {
        VStack(spacing: 28) {
            hero
            GlassEffectContainer(spacing: 14) {
                VStack(spacing: 14) {
                    if !model.isWorking {
                        imagePanel
                        stickPanel
                    }
                    action
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 32)
        .frame(width: 460, height: 620)
        .animation(.smooth(duration: 0.6), value: model.isWorking)
        .containerBackground(for: .window) { Backdrop(phase: model.phase) }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar(removing: .title)
        .toolbar {
            Button("Refresh Drives", systemImage: "arrow.clockwise") { Task { await model.refreshDisks() } }
                .help("Look for USB sticks again")
                .disabled(model.isWorking)
            SettingsLink { Label("Settings", systemImage: "gearshape") }
                .help("Appearance and themes")
        }
        .tint(theme.palette?.main)
        .onChange(of: appearance, initial: true) { appearance.apply() }
        .task {
            // macOS puts the cursor in the only text field, where stray typing would break the hash.
            isHashFocused = false
            await model.refreshDisks()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshDisks() }
        }
        .fileImporter(isPresented: $isChoosingImage, allowedContentTypes: [.diskImage, .data]) { result in
            if case .success(let url) = result { Task { await model.choose(url) } }
        }
        .alert("Erase this drive?", isPresented: $isConfirming, presenting: model.diskSelection) { disk in
            Button("Erase \(disk.name)", role: .destructive) { Task { await model.start(on: disk) } }
            Button("Cancel", role: .cancel) {}
        } message: { disk in
            Text("Everything on \(disk.name) (\(disk.sizeText)) will be permanently deleted. \(contents(of: disk)) This can't be undone.")
        }
    }

    // MARK: Hero

    private var progress: StickProgress? {
        if case .working(let progress) = model.phase { progress } else { nil }
    }

    private var hero: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .padding(26)
                .overlay {
                    if let progress {
                        Circle().stroke(.primary.opacity(0.15), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: progress.fraction)
                            .stroke(.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.smooth, value: progress.fraction)
                    }
                }
                .scaleEffect(model.isWorking ? 1.25 : 1)
                .padding(.vertical, model.isWorking ? 44 : 0)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 30, weight: .semibold))
                    .contentTransition(.numericText())
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxHeight: .infinity)
    }

    private var title: String {
        switch model.phase {
        case .ready: "Make a stick"
        case .working(let progress): progress.fraction.formatted(.percent.precision(.fractionLength(0)))
        case .finished: "Ready to boot"
        case .failed: "Not made"
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .ready: "Windows or Linux, checked byte by byte."
        case .working(let progress): progress.step
        case .finished(let text), .failed(let text): text
        }
    }

    // MARK: Panels

    private var imagePanel: some View {
        panel("opticaldisc") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.image?.lastPathComponent ?? "Image").lineLimit(1).truncationMode(.middle)
                    Text(imageDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Choose…") { isChoosingImage = true }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
            if model.kind != nil {
                TextField("SHA-256", text: $model.sha256, prompt: Text("SHA-256, optional"))
                    .textFieldStyle(.plain)
                    .font(.callout.monospaced())
                    .focused($isHashFocused)
            }
        }
        .glassEffectID("image", in: glass)
    }

    private var imageDetail: String {
        if model.isReadingImage { return "Reading…" }
        if let problem = model.imageProblem { return problem }
        return switch model.kind {
        case .windows: "Windows installer"
        case .raw: "Linux or other bootable image"
        case nil: "Choose an ISO"
        }
    }

    private var stickPanel: some View {
        panel("externaldrive") {
            if model.disks.isEmpty {
                Text("USB stick")
                Text(model.disksProblem ?? "Plug one in, then click Refresh.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Picker("USB stick", selection: $model.diskSelection) {
                    Text("Choose a stick").tag(Disk?.none)
                    ForEach(model.disks) { Text("\($0.name), \($0.sizeText)").tag(Disk?.some($0)) }
                }
                .labelsHidden()
                Text(model.diskSelection.map(contents) ?? "It will be erased.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .glassEffectID("stick", in: glass)
    }

    private func panel(_ symbol: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .glassEffect(in: .rect(cornerRadius: 24))
    }

    @ViewBuilder private var action: some View {
        if model.isWorking {
            Button("Cancel") { model.cancel() }
                .buttonStyle(.glass)
                .controlSize(.extraLarge)
                .glassEffectID("action", in: glass)
        } else {
            Button {
                isConfirming = true
            } label: {
                Text("Erase and Make Stick…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .disabled(!model.canStart)
            .glassEffectID("action", in: glass)
        }
    }

    private func contents(of disk: Disk) -> String {
        disk.volumes.isEmpty ? "It has no named volumes." : "It holds: \(disk.volumes.formatted(.list(type: .and)))."
    }
}
