import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main
struct GT6ForMacApp: App {
    @StateObject private var model = LauncherModel()
    var body: some Scene {
        Window("GT6 for Mac", id: "main") {
            ContentView().environmentObject(model)
                .frame(width: 560, height: 470)
        }
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

@MainActor
final class LauncherModel: ObservableObject {
    enum Phase { case needDisc, needSetup, ready, working, playing }

    @Published var phase: Phase = .needDisc
    @Published var status = ""
    @Published var fraction: Double?
    @Published var error: String?
    @Published var title: GT6Title?
    @Published var isoURL: URL?
    @Published var controller: String?
    @Published var update: Updater.Release?
    @Published var firstStart = true
    @Published var updating = false
    private var state = LauncherState.load()

    init() {
        if let p = state.isoPath, let id = state.titleID, let t = GT6Title.find(id), FileManager.default.fileExists(atPath: p) {
            isoURL = URL(fileURLWithPath: p)
            title = t
        }
        firstStart = (state.playedSeconds ?? 0) < 30 * 60
        refresh()
        Task { update = await Updater.check() }
    }

    var updatesLeft: Int { title.map { Engine.pendingUpdates(for: $0.id).count } ?? 0 }
    var downloadSize: Int64 { title.map { Engine.pendingUpdates(for: $0.id).reduce(0) { $0 + $1.size } } ?? 0 }
    var firmwareReady: Bool { Engine.firmwareInstalled() }
    var settingsReady: Bool { title.map { Engine.settingsDone(for: $0.id) } ?? false }

    func refresh() {
        guard phase != .working, phase != .playing else { return }
        controller = Controllers.connected().first
        if title == nil { phase = .needDisc }
        else if !firmwareReady || updatesLeft > 0 || !settingsReady { phase = .needSetup }
        else { phase = .ready }
    }

    func chooseDisc() {
        let panel = NSOpenPanel()
        panel.title = "Choose your Gran Turismo 6 disc image"
        panel.allowedContentTypes = [UTType(filenameExtension: "iso") ?? .diskImage]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        error = nil
        phase = .working
        status = "Checking the disc image…"
        fraction = nil
        Task.detached {
            let result = Result { try Engine.identifyDisc(url) }
            await MainActor.run {
                self.phase = .needDisc
                switch result {
                case .success(let t):
                    self.title = t
                    self.isoURL = url
                    self.state.isoPath = url.path
                    self.state.titleID = t.id
                    self.state.save()
                case .failure(let e):
                    self.error = e.localizedDescription
                }
                self.refresh()
            }
        }
    }

    func setUp() {
        guard let t = title else { return }
        error = nil
        phase = .working
        let report: Engine.Progress = { text, frac in
            Task { @MainActor in self.status = text; self.fraction = frac }
        }
        Task.detached {
            do {
                try await Engine.installFirmware(progress: report)
                try await Engine.installUpdates(for: t, progress: report)
                report("Setting up the game…", nil)
                try await Patches.refresh(for: t.id)
                try Patches.enable(for: t.id)
                try RPCS3Config.writeGameConfig(for: t.id)
                await MainActor.run { self.phase = .ready; self.refresh() }
            } catch {
                await MainActor.run {
                    self.error = error.localizedDescription
                    self.phase = .needSetup
                    self.refresh()
                }
            }
        }
    }

    func play() {
        guard let t = title, let iso = isoURL else { return }
        guard FileManager.default.fileExists(atPath: iso.path) else {
            error = "The disc image isn't where it was. Choose it again."
            phase = .needDisc
            return
        }
        error = nil
        Task {
            try? await Patches.refresh(for: t.id)     // weekly refresh; never blocks playing
            try? Patches.enable(for: t.id)
            do {
                let p = try Engine.launch(iso: iso, title: t)
                let started = Date()
                phase = .playing
                let watcher = Task.detached { await Engine.closeIfGameCrashes(p) }
                Task.detached {
                    p.waitUntilExit()
                    watcher.cancel()
                    let crashed = p.terminationReason == .uncaughtSignal || Engine.lastRunCrashed
                    await MainActor.run {
                        self.state.playedSeconds = (self.state.playedSeconds ?? 0) + Date().timeIntervalSince(started)
                        self.state.save()
                        self.firstStart = (self.state.playedSeconds ?? 0) < 30 * 60
                        self.phase = .ready
                        if crashed { self.error = "The game stopped unexpectedly. Press Play to start it again." }
                        self.refresh()
                        NSApp.activate()
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func installUpdate() {
        guard let rel = update else { return }
        updating = true
        error = nil
        Task {
            do {
                try await Updater.install(rel) { f in Task { @MainActor in self.fraction = f } }
                NSApp.terminate(nil)
            } catch {
                self.error = error.localizedDescription
                updating = false
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var m: LauncherModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                if let t = m.title, let iso = m.isoURL { discRow(t, iso) }
                main
                if let e = m.error {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            Divider()
            footer
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.refresh() }
    }

    var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("GT6 for Mac").font(.title2.bold())
                Text("Gran Turismo 6 on Apple Silicon, with the Gran Turismo 6 PC emulator").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    func discRow(_ t: GT6Title, _ iso: URL) -> some View {
        HStack {
            Image(systemName: "opticaldisc").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.name).font(.headline)
                Text(iso.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if m.phase != .working && m.phase != .playing {
                Button("Change…") { m.chooseDisc() }.controlSize(.small)
            }
        }
    }

    @ViewBuilder var main: some View {
        switch m.phase {
        case .needDisc:
            VStack(alignment: .leading, spacing: 12) {
                Text("Start with your game").font(.title3.bold())
                Text("Choose the disc image (.iso) you made from your own Gran Turismo 6 disc. "
                     + "Nothing from the game is included with this app.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { m.chooseDisc() } label: { Text("Choose Disc Image…").frame(maxWidth: .infinity) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
            }
        case .needSetup:
            VStack(alignment: .leading, spacing: 10) {
                Text("One-time setup").font(.title3.bold())
                step("PS3 system software, from Sony", done: m.firmwareReady)
                step(m.updatesLeft == 0 ? "Game updates up to 1.22"
                     : "Game updates up to 1.22, from Sony (\(m.updatesLeft) left, \(Engine.sizeText(m.downloadSize)))",
                     done: m.updatesLeft == 0)
                step("Settings and patches for the Mac", done: m.settingsReady)
                Text("Takes a while on the first run. You can leave it running and come back.")
                    .font(.caption).foregroundStyle(.secondary)
                Button { m.setUp() } label: { Text("Set Up").frame(maxWidth: .infinity) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
            }
        case .working:
            VStack(alignment: .leading, spacing: 10) {
                Text(m.status).fixedSize(horizontal: false, vertical: true)
                if let f = m.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
            }
        case .ready:
            VStack(alignment: .leading, spacing: 12) {
                Button { m.play() } label: {
                    Label("Play", systemImage: "play.fill").font(.title2.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .controlSize(.extraLarge).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                if m.firstStart { FirstStartNote() }
            }
        case .playing:
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Gran Turismo 6 is running. Quit the game (⌘Q) to come back here.")
                }
                if m.firstStart { FirstStartNote() }
            }
        }
    }

    func step(_ text: String, done: Bool) -> some View {
        Label(text, systemImage: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? Color.green : Color.secondary)
    }

    var footer: some View {
        HStack(spacing: 14) {
            Label(m.controller ?? "No controller found", systemImage: "gamecontroller")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if let u = m.update {
                if m.updating {
                    ProgressView(value: m.fraction ?? 0).frame(width: 90)
                } else {
                    Button("Update to \(u.version)") { m.installUpdate() }.controlSize(.small)
                }
            }
            Menu {
                Button("Controller and Emulator Settings…") { try? Engine.openRPCS3Window() }
                Button("Show Emulator Log") { NSWorkspace.shared.activateFileViewerSelecting([Paths.rpcs3Log]) }
                Divider()
                Button("About GT6 for Mac") { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repo)/blob/HEAD/docs/macOS.md")!) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(m.phase == .working || m.phase == .playing)
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
    }
}

/// Explains the long first start, so a black screen or "Building…" doesn't look like a hang.
struct FirstStartNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("The first start takes about 20 minutes", systemImage: "hourglass").font(.headline)
            Text("Before the game appears, the emulator translates Gran Turismo 6's PlayStation 3 code into code "
                 + "your Mac can run, and prepares its graphics. The game window shows screens like "
                 + "\u{201C}Compiling PPU modules\u{201D}, \u{201C}Building SPU Cache\u{201D} and \u{201C}Precompiling shaders\u{201D} while it works, and your Mac's "
                 + "fans may speed up. That's normal.")
            Text("It only happens once: the result is saved, and later starts take seconds. For a while you may "
                 + "also see short pauses the first time each track or car appears, while its graphics are "
                 + "prepared. Those go away as you play.")
        }
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }
}
