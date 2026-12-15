import Foundation
import CryptoKit

/// Updates the app from this fork's GitHub Releases. A release carries GT6-for-Mac.zip and
/// GT6-for-Mac.zip.sha256; the download is only installed if its SHA-256 matches.
enum Updater {
    static let repo = "FedorSosnin/Gran-Turismo-6-Mac"
    static let asset = "GT6-for-Mac.zip"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases")!

    struct Release {
        let version: String
        let zip: URL
        let sha256: URL
        let page: URL
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// The newest release, if it is newer than this app. Release tags look like "mac-v1.2.0".
    static func check() async -> Release? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=20")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        // Pre-releases count too: the Mac version is still a work in progress.
        for rel in list where (rel["draft"] as? Bool) != true {
            guard let tag = rel["tag_name"] as? String, tag.hasPrefix("mac-v") else { continue }
            let version = String(tag.dropFirst(5))
            guard isNewer(version, than: currentVersion) else { return nil }
            let assets = rel["assets"] as? [[String: Any]] ?? []
            func url(_ name: String) -> URL? {
                (assets.first { $0["name"] as? String == name }?["browser_download_url"] as? String).flatMap(URL.init)
            }
            guard let zip = url(asset), let sum = url(asset + ".sha256"),
                  let page = (rel["html_url"] as? String).flatMap(URL.init) else { return nil }
            return Release(version: version, zip: zip, sha256: sum, page: page)
        }
        return nil
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Downloads, checks and installs the release over this app, then reopens it.
    static func install(_ rel: Release, progress: @escaping (Double) -> Void) async throws {
        let app = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw LauncherError("This app's folder can't be changed. Download the new version from the releases page instead.")
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("gt6-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent(asset)
        try await Downloader.file(from: rel.zip, to: zip, expectedSize: nil) { done, total in
            progress(total > 0 ? Double(done) / Double(total) : 0)
        }
        let expected = String(decoding: try await Downloader.data(from: rel.sha256), as: UTF8.self)
            .split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        guard try sha256(of: zip) == expected else {
            throw LauncherError("The update didn't pass its checksum, so it wasn't installed.")
        }
        try Engine.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let found = (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? []
        guard let newApp = found.first(where: { $0.pathExtension == "app" }),
              Bundle(url: newApp)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw LauncherError("The update has an unexpected layout, so it wasn't installed.")
        }
        // Swap the apps once this one has quit, then open the new one.
        let script = """
        while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done
        /bin/rm -rf "\(app.path)" && /bin/mv "\(newApp.path)" "\(app.path)" && /usr/bin/open "\(app.path)"
        /bin/rm -rf "\(work.path)"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        try p.run()
    }

    static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var sha = SHA256()
        while let chunk = try h.read(upToCount: 8 << 20), !chunk.isEmpty { sha.update(data: chunk) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
