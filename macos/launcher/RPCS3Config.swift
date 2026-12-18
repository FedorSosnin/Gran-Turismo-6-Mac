import Foundation

/// Writes the RPCS3 settings GT6 needs on a Mac. It only ever adds what is missing or what the
/// launcher wrote itself, so anything a player changes in RPCS3 is kept.
enum RPCS3Config {
    static let marker = "# Written by GT6 for Mac. Change it in RPCS3 and the launcher leaves it alone."

    /// The settings that worked best on Apple Silicon (the Gran Turismo 6 PC launcher's
    /// Force CPU Blit profile, plus Strict Rendering, which removes the pink edges and chrome).
    /// No shader interpreter: on a Mac it hangs the GPU within minutes (Metal "GPU Hang Error",
    /// then VK_ERROR_DEVICE_LOST or the _gcm_intr_thread crash on loading screens). It was also
    /// why Strict Rendering seemed to crash before 0.1.1.
    static let gameConfig = """
    \(marker)
    Core:
      PPU Decoder: Recompiler (LLVM)
      SPU Decoder: Recompiler (LLVM)
      LLVM Precompilation: true
      SPU Block Size: Safe
      Thread Scheduler Mode: Operating System
      RSX FIFO Fetch Accuracy: Atomic
      Accurate RSX reservation access: true
    Video:
      Renderer: Vulkan
      Resolution: 1280x720
      Aspect ratio: 16:9
      Frame limit: Auto
      Shader Mode: Async Recompiler (multi-threaded)
      Write Color Buffers: false
      Read Color Buffers: false
      Force CPU Blit: true
      Disable ZCull Occlusion Queries: true
      Relaxed ZCULL Sync: false
      Accurate ZCULL stats: false
      Handle RSX Memory Tiling: true
      Multithreaded RSX: false
      Strict Rendering Mode: true
      Resolution Scale: 100
    Miscellaneous:
      Show shader compilation hint: false
      Prevent display sleep while running games: true
      Exit RPCS3 when process finishes: true

    """

    static func writeGameConfig(for id: String) throws {
        let url = Paths.rpcs3.appendingPathComponent("custom_configs/config_\(id).yml")
        if let existing = try? String(contentsOf: url, encoding: .utf8), !existing.hasPrefix(marker) {
            return   // the player has their own settings for this game
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try gameConfig.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Everything that has to be right just before the game starts.
    static func prepareForBoot(title: GT6Title) throws {
        try writeGameConfig(for: title.id)
        seedGUI()
        Controllers.configurePlayer1()
    }

    /// RPCS3 shows a "Welcome" dialog on first start that would block the game: turn it off,
    /// keeping every other setting in RPCS3's GUI settings file.
    static func seedGUI() {
        let url = Paths.rpcs3.appendingPathComponent("GuiConfigs/CurrentSettings.ini")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var ini = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        ini = INI.set(ini, section: "main_window", key: "infoBoxEnabledWelcome", value: "false")
        ini = INI.set(ini, section: "Meta", key: "showWelcomeScreen", value: "false")
        ini = INI.set(ini, section: "GSFrame", key: "hideMouseOnIdle", value: "true")
        try? ini.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Minimal editor for RPCS3's Qt INI file: sets one key, leaves everything else as it is.
enum INI {
    static func set(_ text: String, section: String, key: String, value: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let header = "[\(section)]"
        guard let start = lines.firstIndex(of: header) else {
            if !lines.isEmpty { lines.append("") }
            lines += [header, "\(key)=\(value)"]
            return lines.joined(separator: "\n") + "\n"
        }
        var end = lines.count
        for i in (start + 1)..<lines.count where lines[i].hasPrefix("[") { end = i; break }
        if let i = (start + 1..<end).first(where: { lines[$0].hasPrefix("\(key)=") }) {
            lines[i] = "\(key)=\(value)"
        } else {
            lines.insert("\(key)=\(value)", at: end)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The three GT6 patches that work on a Mac, from RPCS3's and AlexHaust's official patch files.
enum Patches {
    static let names = ["Disable MLAA", "Speedboost (disable Write Color Buffers)", "Lamp Glare Intensity"]
    static var dir: URL { Paths.rpcs3.appendingPathComponent("patches") }
    static var configFile: URL { Paths.rpcs3.appendingPathComponent("patch_config.yml") }
    /// RPCS3 also reads "<game ID>_patch.yml", so the player's own imported_patch.yml is never touched.
    static func alexFile(_ id: String) -> URL { dir.appendingPathComponent("\(id)_patch.yml") }
    static let refreshInterval: TimeInterval = 7 * 24 * 3600

    /// Downloads RPCS3's patch list and AlexHaust's GT6 patches when missing or a week old.
    static func refresh(for id: String, force: Bool = false) async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let main = dir.appendingPathComponent("patch.yml")
        if force || isStale(main) {
            let raw = try await Downloader.data(from: URL(string: "https://rpcs3.net/compatibility?patch&api=v1&v=1.2")!)
            guard let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  let yml = json["patch"] as? String, yml.contains("Gran Turismo 6") else {
                throw LauncherError("RPCS3's patch list couldn't be downloaded. Try again later.")
            }
            try yml.write(to: main, atomically: true, encoding: .utf8)
        }
        let alex = alexFile(id)
        if force || isStale(alex) {
            let yml = String(decoding: try await Downloader.data(from: URL(string:
                "https://raw.githubusercontent.com/AlexHaust/granturismo-RPCS3-patches/main/imported_patch.yml")!), as: UTF8.self)
            guard yml.contains("Lamp Glare Intensity") else {
                throw LauncherError("AlexHaust's GT6 patches couldn't be downloaded. Try again later.")
            }
            try yml.write(to: alex, atomically: true, encoding: .utf8)
        }
    }

    private static func isStale(_ url: URL) -> Bool {
        guard let d = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return true }
        return Date().timeIntervalSince(d) > refreshInterval
    }

    /// The patch file block ("PPU-…") for GT6 1.22 of this disc, and the game name it uses.
    static func target(for id: String) -> (hash: String, game: String)? {
        guard let yml = try? String(contentsOf: dir.appendingPathComponent("patch.yml"), encoding: .utf8) else { return nil }
        var hash: String?
        var inSpeedboost = false
        var game: String?
        for line in yml.components(separatedBy: "\n") {
            if line.hasPrefix("PPU-"), line.hasSuffix(":") { hash = String(line.dropLast()); inSpeedboost = false; continue }
            if line.hasPrefix("  \""), !line.hasPrefix("   ") { inSpeedboost = line.hasPrefix("  \"Speedboost"); continue }
            guard inSpeedboost else { continue }
            if line.hasPrefix("      "), !line.hasPrefix("       "), line.hasSuffix(":") {
                game = String(line.dropFirst(6).dropLast())
            } else if line.contains("\(id): [ 01.22 ]"), let h = hash, let g = game {
                return (h, g)
            }
        }
        return nil
    }

    static func enabled(for id: String) -> Bool {
        guard let t = target(for: id), let cfg = try? String(contentsOf: configFile, encoding: .utf8),
              let block = block(t.hash, in: cfg) else { return false }
        return block.contains("\"Disable MLAA\":") && block.contains("\"Speedboost (disable Write Color Buffers)\":")
    }

    /// Turns the patches on for this disc. Patches the player already set (on or off) are left alone.
    static func enable(for id: String) throws {
        guard let t = target(for: id) else {
            throw LauncherError("RPCS3's patch list has no GT6 1.22 entry for \(id).")
        }
        let hasLamp = ((try? String(contentsOf: alexFile(id), encoding: .utf8)) ?? "").contains(t.hash)
        func entry(_ name: String) -> String {
            var s = "  \"\(name)\":\n    \(t.game):\n      \(id):\n        01.22:\n          Enabled: true\n"
            if name == "Lamp Glare Intensity" { s += "          Configurable Values:\n            \"Glare Intensity\": 0\n" }
            return s
        }
        var cfg = (try? String(contentsOf: configFile, encoding: .utf8)) ?? ""
        let wanted = names.filter { $0 != "Lamp Glare Intensity" || hasLamp }
        if let existing = block(t.hash, in: cfg) {
            let missing = wanted.filter { !existing.contains("\"\($0)\":") }
            guard !missing.isEmpty, let r = cfg.range(of: "\(t.hash):\n") else { return }
            cfg.insert(contentsOf: missing.map(entry).joined(), at: r.upperBound)
        } else {
            if !cfg.isEmpty, !cfg.hasSuffix("\n") { cfg += "\n" }
            cfg += "\(t.hash):\n" + wanted.map(entry).joined()
        }
        try cfg.write(to: configFile, atomically: true, encoding: .utf8)
    }

    /// The lines under one top-level "PPU-…:" key of patch_config.yml.
    private static func block(_ hash: String, in cfg: String) -> String? {
        let lines = cfg.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "\(hash):") else { return nil }
        let rest = lines[(start + 1)...].prefix { $0.isEmpty || $0.hasPrefix(" ") }
        return rest.joined(separator: "\n")
    }
}

/// Picks player 1's controller the way the Gran Turismo 6 PC launcher does: the first gamepad
/// that SDL finds, named exactly as RPCS3's SDL handler names it.
enum Controllers {
    static var file: URL { Paths.rpcs3.appendingPathComponent("input_configs/global/Default.yml") }

    /// Gamepad names as RPCS3 shows them ("PS4 Controller 1"), from the bundled gt6-pads tool.
    static func connected() -> [String] {
        guard let out = try? Engine.run(Paths.padsTool.path, []) else { return [] }
        return out.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    static func currentPlayer1() -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let sec = section(text)
        guard let dev = sec.first(where: { $0.hasPrefix("  Device:") }) else { return nil }
        return dev.dropFirst(9).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    /// Sets player 1 to the first gamepad found. Keeps the current setup when it already uses
    /// that pad (so custom button maps survive) or when no gamepad is connected.
    static func configurePlayer1() {
        guard let pad = connected().first else { return }
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let sec = section(text)
        if sec.contains("  Handler: SDL"), sec.contains("  Device: \"\(pad)\"") || sec.contains("  Device: \(pad)") { return }
        var lines = text.components(separatedBy: "\n")
        if let start = lines.firstIndex(of: "Player 1 Input:") {
            var end = start + 1
            while end < lines.count, lines[end].hasPrefix(" ") || lines[end].isEmpty, end < lines.count { end += 1 }
            lines.removeSubrange(start..<end)
        }
        lines.removeAll { $0.isEmpty }
        let mine = ["Player 1 Input:", "  Handler: SDL", "  Device: \"\(pad)\""]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? ((mine + lines).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    private static func section(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "Player 1 Input:") else { return [] }
        return Array(lines[(start + 1)...].prefix { $0.hasPrefix(" ") })
    }
}
