import Foundation
import CryptoKit

/// Readers for the few PS3 file formats the launcher needs: PARAM.SFO and .pkg update packages.
enum PS3Formats {

    /// Parses a PARAM.SFO into key -> string (integers become decimal strings).
    static func parseSFO(_ data: Data) -> [String: String] {
        func u16(_ o: Int) -> Int { Int(data[o]) | Int(data[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard data.count >= 20, data.prefix(4) == Data([0x00, 0x50, 0x53, 0x46]) else { return [:] }
        let keyTable = u32(8), dataTable = u32(12), count = u32(16)
        var out: [String: String] = [:]
        for i in 0..<count {
            let e = 20 + i * 16
            guard e + 16 <= data.count else { break }
            let keyOff = u16(e), fmt = u16(e + 2), len = u32(e + 4), dataOff = u32(e + 12)
            let ks = keyTable + keyOff
            guard ks < data.count, let ke = data[ks...].firstIndex(of: 0) else { continue }
            let key = String(decoding: data[ks..<ke], as: UTF8.self)
            let ds = dataTable + dataOff
            guard ds + len <= data.count else { continue }
            if fmt == 0x0404, len >= 4 {
                out[key] = String(u32(ds))
            } else {
                let raw = data[ds..<(ds + len)]
                let end = raw.firstIndex(of: 0) ?? raw.endIndex
                out[key] = String(decoding: raw[raw.startIndex..<end], as: UTF8.self)
            }
        }
        return out
    }

    static func readSFO(at url: URL) -> [String: String] {
        guard let d = try? Data(contentsOf: url) else { return [:] }
        return parseSFO(d)
    }

    /// A PS3 .pkg ends with 32 bytes whose first 20 are the SHA-1 of everything before them.
    /// `progress` gets (bytes checked, total).
    static func pkgChecksumOK(_ url: URL, progress: (Int64, Int64) -> Void) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd(), size > 32 else { return false }
        let body = Int64(size) - 32
        try? h.seek(toOffset: 0)
        var sha = Insecure.SHA1()
        var done: Int64 = 0
        while done < body {
            let n = Int(min(8 << 20, body - done))
            guard let chunk = try? h.read(upToCount: n), !chunk.isEmpty else { return false }
            sha.update(data: chunk)
            done += Int64(chunk.count)
            progress(done, body)
        }
        guard let tail = try? h.read(upToCount: 20) else { return false }
        return Data(sha.finalize()) == tail
    }
}
