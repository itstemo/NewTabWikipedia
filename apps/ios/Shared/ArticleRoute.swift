import Foundation

/// Deep link to one article. Page ids are only unique within a Wikipedia
/// edition, so links carry both:
///
///     wikipedia-newtab://article/<edition>/<pageId>
///
/// Legacy links (`…/article/<pageId>`) from widgets rendered by older builds
/// still parse, with `edition == nil`.
struct ArticleRoute: Equatable {
    static let scheme = "wikipedia-newtab"
    static let host = "article"

    let edition: String?
    let pageId: Int

    init(edition: String?, pageId: Int) {
        self.edition = edition.flatMap { Self.isValidEdition($0) ? $0 : nil }
        self.pageId = pageId
    }

    init(article: Article) {
        self.init(edition: article.edition, pageId: article.pageId)
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == Self.host else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch parts.count {
        case 1:
            guard let id = Int(parts[0]), id > 0 else { return nil }
            self.init(edition: nil, pageId: id)
        case 2:
            let edition = parts[0].lowercased()
            guard Self.isValidEdition(edition), let id = Int(parts[1]), id > 0 else { return nil }
            self.init(edition: edition, pageId: id)
        default:
            return nil
        }
    }

    var url: URL {
        let path = edition.map { "\($0)/\(pageId)" } ?? "\(pageId)"
        // Safe: edition is validated to [a-z0-9-], pageId is an integer.
        return URL(string: "\(Self.scheme)://\(Self.host)/\(path)")!
    }

    /// Edition codes become API hostnames, so links from outside the app
    /// must not be able to inject anything else ("en", "simple", "zh-min-nan").
    static func isValidEdition(_ code: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        return (2...24).contains(code.count)
            && code.first?.isLetter == true
            && code.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// The article this route points at. Legacy routes match any edition,
    /// preferring `preferredEdition` (the user's language).
    func match(in articles: [Article], preferredEdition: String) -> Article? {
        let sameId = articles.filter { $0.pageId == pageId }
        if let edition { return sameId.first { $0.edition == edition } }
        return sameId.first { $0.edition == preferredEdition } ?? sameId.first
    }
}
