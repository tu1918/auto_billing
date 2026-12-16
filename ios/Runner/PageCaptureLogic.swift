import Foundation

enum PageIngressReason {
    case empty
    case tooLarge
    case privacy
}

struct PageIngressDecision {
    let allowed: Bool
    let reason: PageIngressReason?
    let payload: String
}

enum PageIngressGuard {
    static func inspect(
        lines rawLines: [String],
        rules: PageWordRules,
        enforcePrivacyWords: Bool = true
    ) -> PageIngressDecision {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let payload = lines.joined(separator: "\n")
        guard !lines.isEmpty else {
            return .rejected(.empty, payload: payload)
        }
        guard lines.count <= 400, payload.utf8.count <= 8_000 else {
            return .rejected(.tooLarge, payload: payload)
        }
        guard !enforcePrivacyWords || !rules.privacyWords.contains(where: { word in
            lines.contains(where: { $0.contains(word) })
        }) else {
            return .rejected(.privacy, payload: payload)
        }
        return PageIngressDecision(
            allowed: true,
            reason: nil,
            payload: payload
        )
    }
}

extension PageIngressDecision {
    static func rejected(
        _ reason: PageIngressReason,
        payload: String
    ) -> PageIngressDecision {
        PageIngressDecision(
            allowed: false,
            reason: reason,
            payload: payload
        )
    }
}
