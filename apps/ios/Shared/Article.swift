import Foundation

struct Article: Codable, Identifiable {
    let pageId: Int
    let title: String
    let description: String
    let extract: String
    let url: URL
    let imageURL: URL?

    /// Wikipedia language edition, read from the article URL host
    /// ("de.wikipedia.org" → "de"). Derived rather than stored, so articles
    /// cached by older builds decode unchanged.
    var edition: String {
        url.host?.split(separator: ".").first.map { String($0).lowercased() } ?? "en"
    }

    /// Page ids are only unique within an edition — "en:819".
    var key: String { "\(edition):\(pageId)" }

    var id: String { key }
}

// MARK: - API shapes

struct WikiQueryResponse: Decodable {
    struct Query: Decodable {
        let pages: [Page]?
        let categorymembers: [Member]?
    }
    struct Page: Decodable {
        struct Properties: Decodable { let disambiguation: String? }
        let pageprops: Properties?
        let pageid: Int?
        let title: String?
        let description: String?
        let extract: String?
        let fullurl: String?
        let thumbnail: Thumb?
        let original: Thumb?
    }
    struct Member: Decodable {
        let pageid: Int?
    }
    struct Thumb: Decodable {
        let source: String?
        let width: Int?
    }
    /// Continuation for list=categorymembers (`cmcontinue`).
    struct Continue: Decodable {
        let cmcontinue: String?
    }
    let query: Query?
    let `continue`: Continue?
}
