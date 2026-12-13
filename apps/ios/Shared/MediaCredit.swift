import Foundation

enum MediaCredit {
    /// Thumbnail filenames can be truncated or rasterized. The parent
    /// directory contains the original file name, including its extension.
    static func filePage(for source: URL?) -> URL? {
        guard let source, source.scheme == "https", let host = source.host,
              source.port == nil || source.port == 443 else { return nil }
        let path = source.pathComponents
        guard path.starts(with: ["/", "wikipedia", "commons"]) else { return nil }
        let thumb = path.count == 8 && path[3] == "thumb"
        guard host == "upload.wikimedia.org" || (thumb && host == "thumb.wikimedia.org") else { return nil }
        guard thumb || path.count == 6 else { return nil }
        let offset = thumb ? 4 : 3
        guard path[offset].count == 1, path[offset + 1].count == 2,
              (path[offset] + path[offset + 1]).allSatisfy({ $0.isHexDigit }) else { return nil }
        let name = path[offset + 2]
        guard !name.contains("/"), !name.isEmpty else { return nil }
        return URL(string: "https://commons.wikimedia.org/wiki/")?
            .appendingPathComponent("File:" + name)
    }
}
