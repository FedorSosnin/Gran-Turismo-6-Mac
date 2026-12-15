import Foundation

/// Everything the launcher does besides drawing the window: checking the disc, installing the
/// PS3 system software and game updates from Sony, writing RPCS3's settings, and starting the game.
/// Mirrors what the Gran Turismo 6 PC launcher does on Windows and Linux.
struct LauncherError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// The GT6 discs the Gran Turismo 6 PC launcher supports (same list as its update catalogue).
struct GT6Title {
    let id: String
    let name: String
    static let all: [GT6Title] = [
        .init(id: "BCUS98296", name: "Gran Turismo 6 (USA)"),
        .init(id: "BCUS99247", name: "Gran Turismo 6 Ayrton Senna Special Edition (USA)"),
        .init(id: "BCES01893", name: "Gran Turismo 6 (Europe)"),
        .init(id: "BCES01977", name: "Gran Turismo 6 Anniversary Edition (Europe)"),
        .init(id: "BCJS37016", name: "Gran Turismo 6 (Japan)"),
        .init(id: "BCAS25018", name: "Gran Turismo 6 (Asia)"),
    ]
    static func find(_ id: String) -> GT6Title? { all.first { $0.id == id } }
}

struct UpdatePkg: Decodable {
    let version: String
    let url: String
    let size: Int64
    var filename: String { URL(string: url)?.lastPathComponent ?? "\(version).pkg" }
}

enum Paths {
    /// RPCS3 finds its folder through $HOME, so the launcher does too (it matters only for tests).
    static let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory())
    /// RPCS3 on macOS always uses this folder (it ignores RPCS3_CONFIG_DIR and portable folders).
    static let rpcs3 = home.appendingPathComponent("Library/Application Support/rpcs3")
    static let launcher = home.appendingPathComponent("Library/Application Support/GT6 for Mac")
    static let downloads = home.appendingPathComponent("Library/Caches/GT6 for Mac/downloads")
    static let rpcs3Log = home.appendingPathComponent("Library/Caches/rpcs3/RPCS3.log")
    static var rpcs3Binary: URL {
        Bundle.main.resourceURL!.appendingPathComponent("RPCS3-GT6.app/Contents/MacOS/rpcs3")
    }
    static var padsTool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/gt6-pads") }
    static func gameDir(_ id: String) -> URL { rpcs3.appendingPathComponent("dev_hdd0/game/\(id)") }
}

/// Saved between launches: which disc image to boot.
struct LauncherState: Codable {
    var isoPath: String?
    var titleID: String?
    /// Total time the game has run. Under 30 minutes, the first start's preparation may still be going.
    var playedSeconds: Double?

    static var file: URL { Paths.launcher.appendingPathComponent("state.json") }
    static func load() -> LauncherState {
        guard let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(LauncherState.self, from: d)
        else { return LauncherState() }
        return s
    }
    func save() {
        try? FileManager.default.createDirectory(at: Paths.launcher, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }
}

enum Engine {
    static let targetVersion = "01.22"

    // MARK: - Disc

    /// Opens the disc image read-only, checks it is a supported, decrypted GT6 disc, and returns its title.
    static func identifyDisc(_ iso: URL) throws -> GT6Title {
        let mount = try attach(iso)
        defer { detach(mount) }
        let sfo = PS3Formats.readSFO(at: mount.appendingPathComponent("PS3_GAME/PARAM.SFO"))
        guard let id = sfo["TITLE_ID"], !id.isEmpty else {
            throw LauncherError("This doesn't look like a PS3 disc image. Choose the .iso of your Gran Turismo 6 disc.")
        }
        guard let title = GT6Title.find(id) else {
            throw LauncherError("This disc is \(sfo["TITLE"] ?? id) (\(id)), not a supported Gran Turismo 6 disc.")
        }
        let eboot = mount.appendingPathComponent("PS3_GAME/USRDIR/EBOOT.BIN")
        guard let h = try? FileHandle(forReadingFrom: eboot) else {
            throw LauncherError("This disc image is incomplete (no EBOOT.BIN). Make the image of your disc again.")
        }
        let magic = (try? h.read(upToCount: 4)) ?? Data()
        try? h.close()
        guard magic == Data("SCE\0".utf8) || magic == Data([0x7F, 0x45, 0x4C, 0x46]) else {
            throw LauncherError("This disc image is still encrypted, so the emulator can't start it. "
                + "Images in the Redump style have to be decrypted with their disc key (.dkey) first, "
                + "for example with PS3Dec. Then choose the decrypted .iso.")
        }
        return title
    }

    private static func attach(_ iso: URL) throws -> URL {
        let out = try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noverify", "-plist", iso.path])
        guard let plist = try? PropertyListSerialization.propertyList(from: Data(out.utf8), format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mp = entities.compactMap({ $0["mount-point"] as? String }).first
        else { throw LauncherError("macOS couldn't open this disc image.") }
        return URL(fileURLWithPath: mp)
    }

    private static func detach(_ mount: URL) {
        _ = try? run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
    }

    // MARK: - What's installed

    static func firmwareInstalled() -> Bool {
        let mod = Paths.rpcs3.appendingPathComponent("dev_flash/vsh/module")
        return ((try? FileManager.default.contentsOfDirectory(atPath: mod.path))?.count ?? 0) > 50
    }

    static func installedVersion(_ id: String) -> String? {
        let v = PS3Formats.readSFO(at: Paths.gameDir(id).appendingPathComponent("PARAM.SFO"))["APP_VER"]
        return (v?.isEmpty ?? true) ? nil : v
    }

    static func updates(for id: String) -> [UpdatePkg] {
        guard let url = Bundle.main.url(forResource: "gt6_updates", withExtension: "json"),
              let d = try? Data(contentsOf: url),
              let all = try? JSONDecoder().decode([String: [UpdatePkg]].self, from: d)
        else { return [] }
        return (all[id] ?? []).filter { $0.version <= targetVersion }
    }

    /// Updates still to install, in order.
    static func pendingUpdates(for id: String) -> [UpdatePkg] {
        let current = installedVersion(id) ?? "01.00"
        return updates(for: id).filter { $0.version > current }
    }

    static func settingsDone(for id: String) -> Bool {
        FileManager.default.fileExists(atPath: Paths.rpcs3.appendingPathComponent("custom_configs/config_\(id).yml").path)
            && Patches.enabled(for: id)
    }

    // MARK: - Installing

    typealias Progress = (_ text: String, _ fraction: Double?) -> Void

    static func installFirmware(progress: @escaping Progress) async throws {
        if firmwareInstalled() { return }
        progress("Finding the PS3 system software on Sony's servers…", nil)
        let list = try await Downloader.text(from: URL(string: "http://fus01.ps3.update.playstation.net/update/ps3/list/us/ps3-updatelist.txt")!)
        guard let r = list.range(of: #"CDN=(http[^;]+PS3UPDAT\.PUP)"#, options: .regularExpression) else {
            throw LauncherError("Couldn't find the PS3 system software in Sony's update list. Try again later.")
        }
        let url = URL(string: String(list[r].dropFirst(4)))!
        let dest = Paths.downloads.appendingPathComponent("PS3UPDAT.PUP")
        try await Downloader.file(from: url, to: dest, expectedSize: nil) { done, total in
            progress("Downloading the PS3 system software… \(sizeText(done)) of \(sizeText(total))",
                     total > 0 ? Double(done) / Double(total) : nil)
        }
        progress("Installing the PS3 system software…", nil)
        try runRPCS3(["--installfw", dest.path, "--headless"])
        guard firmwareInstalled() else {
            throw LauncherError("The PS3 system software didn't install. Details are in RPCS3's log.")
        }
        try? FileManager.default.removeItem(at: dest)
    }

    static func installUpdates(for title: GT6Title, progress: @escaping Progress) async throws {
        let todo = pendingUpdates(for: title.id)
        guard !todo.isEmpty else { return }
        let free = (try? Paths.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? Int64.max
        let need = todo.reduce(Int64(0)) { $0 + $1.size } + 4_000_000_000
        guard free > need else {
            throw LauncherError("Not enough free space: the updates need about \(sizeText(need)), "
                + "and \(sizeText(free)) is free.")
        }
        for (i, p) in todo.enumerated() {
            let step = "Update \(p.version) (\(i + 1) of \(todo.count))"
            let dest = Paths.downloads.appendingPathComponent(p.filename)
            try await Downloader.file(from: URL(string: p.url)!, to: dest, expectedSize: p.size) { done, total in
                progress("Downloading \(step)… \(sizeText(done)) of \(sizeText(total))",
                         (Double(i) + 0.8 * Double(done) / Double(max(total, 1))) / Double(todo.count))
            }
            let ok = PS3Formats.pkgChecksumOK(dest) { done, total in
                progress("Checking \(step)…", (Double(i) + 0.8 + 0.1 * Double(done) / Double(total)) / Double(todo.count))
            }
            guard ok else {
                try? FileManager.default.removeItem(at: dest)
                throw LauncherError("\(step) was damaged while downloading. It was deleted: press Set Up again.")
            }
            progress("Installing \(step)…", (Double(i) + 0.9) / Double(todo.count))
            try runRPCS3(["--installpkg", dest.path, "--headless"])
            guard installedVersion(title.id) == p.version else {
                throw LauncherError("\(step) didn't install. Details are in RPCS3's log.")
            }
            try? FileManager.default.removeItem(at: dest)
        }
    }

    // MARK: - Playing

    @discardableResult
    static func launch(iso: URL, title: GT6Title) throws -> Process {
        try RPCS3Config.prepareForBoot(title: title)
        let p = Process()
        p.executableURL = Paths.rpcs3Binary
        p.arguments = ["--no-gui", "--fullscreen", iso.path]
        p.environment = rpcs3Environment()
        try p.run()
        return p
    }

    /// Set when RPCS3 reported a fatal error and the launcher closed it.
    nonisolated(unsafe) static var lastRunCrashed = false

    /// When the emulated game crashes, RPCS3 stays open on a frozen picture ("The PS3 application
    /// has likely crashed"). Watch its log for a fatal error and close it, so the player gets back
    /// to the launcher instead of a stuck window.
    static func closeIfGameCrashes(_ p: Process) async {
        lastRunCrashed = false
        var offset: UInt64 = 0
        let fatal = Data("\n\u{00B7}F ".utf8)
        while p.isRunning, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard let h = try? FileHandle(forReadingFrom: Paths.rpcs3Log) else { continue }
            let size = (try? h.seekToEnd()) ?? 0
            if size < offset { offset = 0 }            // a new log was started
            try? h.seek(toOffset: offset)
            let chunk = (try? h.readToEnd()) ?? Data()
            try? h.close()
            if chunk.range(of: fatal) != nil {
                lastRunCrashed = true
                try? await Task.sleep(for: .seconds(3))   // let RPCS3 finish writing its log
                if p.isRunning { p.terminate() }
                return
            }
            offset = size > 2 ? size - 2 : 0              // overlap, so a split marker is still found
        }
    }

    /// Opens RPCS3's own window, for controller and other settings.
    static func openRPCS3Window() throws {
        RPCS3Config.seedGUI()
        let p = Process()
        p.executableURL = Paths.rpcs3Binary
        p.environment = rpcs3Environment()
        try p.run()
    }

    // MARK: - Helpers

    static func rpcs3Environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["GT6_LAUNCHER"] = "1"   // the GT6-patched RPCS3 then skips its experimental build warning
        return env
    }

    static func runRPCS3(_ args: [String]) throws {
        RPCS3Config.seedGUI()
        let p = Process()
        p.executableURL = Paths.rpcs3Binary
        p.arguments = args
        p.environment = rpcs3Environment()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw LauncherError("\(URL(fileURLWithPath: tool).lastPathComponent) failed.") }
        return String(decoding: out, as: UTF8.self)
    }

    static func sizeText(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(n, 0), countStyle: .file)
    }
}

/// Plain sequential downloads with progress.
enum Downloader {
    static func text(from url: URL) async throws -> String {
        let (d, r) = try await URLSession.shared.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw LauncherError("Download failed: \(url.host ?? "")") }
        return String(decoding: d, as: UTF8.self)
    }

    static func data(from url: URL) async throws -> Data {
        let (d, r) = try await URLSession.shared.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw LauncherError("Download failed: \(url.host ?? "")") }
        return d
    }

    /// Downloads to `dest` unless a complete copy (of `expectedSize`, when given) is already there.
    static func file(from url: URL, to dest: URL, expectedSize: Int64?,
                     progress: @escaping (Int64, Int64) -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = expectedSize, let have = (try? fm.attributesOfItem(atPath: dest.path))?[.size] as? Int64, have == size {
            progress(size, size)
            return
        }
        let delegate = ProgressDelegate(progress)
        let (tmp, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw LauncherError("Download failed from \(url.host ?? "Sony's server"). Check your internet connection.")
        }
        if let size = expectedSize, let got = (try? fm.attributesOfItem(atPath: tmp.path))?[.size] as? Int64, got != size {
            throw LauncherError("A download from Sony was incomplete. Press Set Up to try again.")
        }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate {
        let report: (Int64, Int64) -> Void
        init(_ r: @escaping (Int64, Int64) -> Void) { report = r }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            report(totalBytesWritten, totalBytesExpectedToWrite)
        }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}
