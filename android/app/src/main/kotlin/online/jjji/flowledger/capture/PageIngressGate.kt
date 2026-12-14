package online.jjji.flowledger.capture

object PageIngressGate {
    const val REASON_EDITABLE = "editable"
    const val REASON_TRUNCATED = "truncated"
    const val REASON_PRIVACY = "privacy"

    fun rejectReason(
        editable: Boolean,
        truncated: Boolean,
        lines: List<String>,
        privacyWords: List<String>,
    ): String? {
        if (editable) return REASON_EDITABLE
        if (truncated) return REASON_TRUNCATED
        if (lines.any { line -> privacyWords.any(line::contains) }) {
            return REASON_PRIVACY
        }
        return null
    }
}
