import Foundation

enum SayItError: LocalizedError {
    case recordingFailed
    case missingOpenAIKey
    case invalidEndpointURL
    case invalidResponse
    case transcriptionFailed(String)

    var errorDescription: String? {
        switch self {
        case .recordingFailed:
            "Could not start recording from the microphone."
        case .missingOpenAIKey:
            "Add your OpenAI API key or switch to the local backend."
        case .invalidEndpointURL:
            "The local transcription endpoint URL is invalid."
        case .invalidResponse:
            "The transcription service returned an invalid response."
        case .transcriptionFailed(let message):
            "Transcription service error: \(message)"
        }
    }
}
