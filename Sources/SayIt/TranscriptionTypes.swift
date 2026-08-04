import Foundation

enum TranscriptionBackend: String, CaseIterable, Identifiable {
    case openAI
    case local

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAI:
            "OpenAI"
        case .local:
            "Local Whisper"
        }
    }
}

enum TranscriptionLanguage: String, CaseIterable, Identifiable {
    case automatic
    case polish
    case english

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic:
            "Auto"
        case .polish:
            "Polish"
        case .english:
            "English"
        }
    }

    var apiCode: String? {
        switch self {
        case .automatic:
            nil
        case .polish:
            "pl"
        case .english:
            "en"
        }
    }
}

struct TranscriptionRequest {
    let audioURL: URL
    let backend: TranscriptionBackend
    let language: TranscriptionLanguage
    let model: String
    let endpointURL: URL
    let apiKey: String?
    let prompt: String
}

struct TranscriptionResult {
    let text: String
    let detectedLanguageCode: String?
    let responseFormat: String
}
