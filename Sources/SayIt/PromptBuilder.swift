import Foundation

enum PromptBuilder {
    static func makePrompt(
        language: TranscriptionLanguage,
        technicalTerms: String,
        includeFormattingHints: Bool
    ) -> String {
        var parts: [String] = []

        switch language {
        case .automatic:
            parts.append("The speaker may use Polish or English. Keep the transcript in the language that was spoken.")
        case .polish:
            parts.append("Transcribe Polish speech accurately. Preserve occasional English technical terms and acronyms.")
        case .english:
            parts.append("Transcribe English speech accurately. Preserve technical terms and acronyms.")
        }

        if includeFormattingHints {
            parts.append("Use natural punctuation, capitalization, and paragraphing. Do not summarize or rewrite the meaning.")
        }

        let cleanedTerms = technicalTerms
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        if !cleanedTerms.isEmpty {
            parts.append("Technical vocabulary to preserve exactly when spoken: \(cleanedTerms).")
        }

        return parts.joined(separator: " ")
    }
}
