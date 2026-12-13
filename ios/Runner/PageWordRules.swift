import Foundation

struct PageWordRules: Decodable {
    let version: Int
    let privacyWords: [String]
    let pageKinds: [String: [String]]

    static func load(from url: URL) throws -> PageWordRules {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(PageWordRules.self, from: data)
    }

    static func loadFromBundle(_ bundle: Bundle = .main) -> PageWordRules? {
        let candidates = [
            bundle.url(
                forResource: "page_words",
                withExtension: "json",
                subdirectory: "flutter_assets/assets/ios"
            ),
            bundle.url(
                forResource: "page_words",
                withExtension: "json",
                subdirectory: "assets/ios"
            ),
            bundle.url(forResource: "page_words", withExtension: "json"),
        ]
        for case let url? in candidates {
            if let rules = try? load(from: url) {
                return rules
            }
        }
        return nil
    }

}
