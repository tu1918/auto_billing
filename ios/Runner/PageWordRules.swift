import Foundation

struct PageWordRules: Decodable {
    let version: Int
    let successWords: [String]
    let privacyWords: [String]
    let channels: [String: [String]]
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

    func source(in lines: [String], hint: String?) -> SourceMatch? {
        let normalizedHint = normalizeSource(hint)
        let contentMatches = channels.compactMap { key, words -> (String, Int)? in
            let count = words.reduce(0) { total, word in
                total + (lines.contains(where: { $0.contains(word) }) ? 1 : 0)
            }
            return count > 0 ? (normalizeSource(key) ?? key, count) : nil
        }
        let best = contentMatches.sorted {
            if $0.1 == $1.1 { return $0.0 < $1.0 }
            return $0.1 > $1.1
        }.first
        guard let best else {
            guard let normalizedHint else { return nil }
            return SourceMatch(key: normalizedHint, confidence: "high")
        }
        let conflict = normalizedHint != nil && normalizedHint != best.0
        return SourceMatch(
            key: best.0,
            confidence: conflict ? "low" : "high"
        )
    }

    func normalizeSource(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty { return nil }
        let plain = trimmed.replacingOccurrences(of: "ios.", with: "")
        return channels.keys.contains(plain) ? plain : nil
    }
}

struct SourceMatch {
    let key: String
    let confidence: String

    var package: String { "ios.\(key)" }
}
