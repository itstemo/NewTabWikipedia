import Foundation

/// Which Wikipedia edition a fresh install starts with. The in-app
/// "Article language" setting owns the choice from then on; this only seeds it.
enum ArticleLanguage {
    static let fallback = "en"

    /// The first of the person's preferred languages that has a Wikipedia
    /// edition in `supported`, else English. Accepts BCP 47 identifiers
    /// ("es-MX", "zh-Hans-CN", "pt_BR") and ignores everything but the
    /// language subtag.
    static func defaultCode(preferred: [String] = Locale.preferredLanguages,
                            supported: [String] = WikipediaClient.languages.map(\.code)) -> String {
        for identifier in preferred {
            let separators = CharacterSet(charactersIn: "-_")
            guard let subtag = identifier.components(separatedBy: separators).first?.lowercased(),
                  supported.contains(subtag) else { continue }
            return subtag
        }
        return fallback
    }
}
