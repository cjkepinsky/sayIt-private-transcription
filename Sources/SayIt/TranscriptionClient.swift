import Foundation
import OSLog

final class TranscriptionClient {
    private let logger = Logger(subsystem: "com.krzysztof.sayit", category: "transcription")

    func transcribe(_ transcriptionRequest: TranscriptionRequest) async throws -> TranscriptionResult {
        if transcriptionRequest.backend == .openAI {
            let key = transcriptionRequest.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !key.isEmpty else {
                throw SayItError.missingOpenAIKey
            }
        }

        var request = URLRequest(url: transcriptionRequest.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = TranscriptionRetryPolicy.requestTimeout

        if let apiKey = transcriptionRequest.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let responseFormat = responseFormat(for: transcriptionRequest.backend)

        let body = try multipartBody(for: transcriptionRequest, boundary: boundary, prompt: transcriptionRequest.prompt, responseFormat: responseFormat)
        let (data, response) = try await uploadWithRetry(request: request, body: body)
        let result = try parseTranscriptionResponse(data: data, response: response, responseFormat: responseFormat)
        logMetadata(result, request: transcriptionRequest)

        guard shouldRetryEmptyLocalResponse(text: result.text, transcriptionRequest: transcriptionRequest) else {
            return result
        }

        logger.warning("Local transcription returned empty text; retrying once without prompt.")
        let fallbackBody = try multipartBody(for: transcriptionRequest, boundary: boundary, prompt: nil, responseFormat: responseFormat)
        let (fallbackData, fallbackResponse) = try await uploadWithRetry(request: request, body: fallbackBody)
        let fallbackResult = try parseTranscriptionResponse(data: fallbackData, response: fallbackResponse, responseFormat: responseFormat)
        logMetadata(fallbackResult, request: transcriptionRequest)
        return fallbackResult
    }

    private func multipartBody(for transcriptionRequest: TranscriptionRequest, boundary: String, prompt: String?, responseFormat: String) throws -> Data {
        try MultipartFormData(boundary: boundary)
            .addingField(name: "model", value: transcriptionRequest.model.isEmpty ? "whisper-1" : transcriptionRequest.model)
            .addingOptionalField(name: "language", value: transcriptionRequest.language.apiCode)
            .addingOptionalField(name: "prompt", value: prompt)
            .addingField(name: "response_format", value: responseFormat)
            .addingFile(
                name: "file",
                filename: transcriptionRequest.audioURL.lastPathComponent,
                contentType: audioContentType(for: transcriptionRequest.audioURL),
                fileURL: transcriptionRequest.audioURL
            )
            .finalized()
    }

    private func shouldRetryEmptyLocalResponse(text: String, transcriptionRequest: TranscriptionRequest) -> Bool {
        transcriptionRequest.backend == .local
            && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !transcriptionRequest.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func uploadWithRetry(request: URLRequest, body: Data) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error?

        for attempt in 1...TranscriptionRetryPolicy.maxAttempts {
            do {
                let startedAt = Date()
                logger.info("Transcription upload attempt \(attempt, privacy: .public)/\(TranscriptionRetryPolicy.maxAttempts, privacy: .public), body \(body.count, privacy: .public) bytes, timeout \(TranscriptionRetryPolicy.requestTimeout, privacy: .public)s.")
                let (data, httpResponse) = try await uploadOnce(request: request, body: body)
                let elapsed = Date().timeIntervalSince(startedAt)

                logger.info("Transcription upload attempt \(attempt, privacy: .public) finished with HTTP \(httpResponse.statusCode, privacy: .public) in \(elapsed, format: .fixed(precision: 2), privacy: .public)s.")

                guard (200..<300).contains(httpResponse.statusCode) else {
                    let serviceError = transcriptionServiceError(data: data, statusCode: httpResponse.statusCode)
                    lastError = serviceError.error

                    guard shouldRetry(response: httpResponse, message: serviceError.message, attempt: attempt) else {
                        throw serviceError.error
                    }

                    logger.warning("Retrying transcription after HTTP \(httpResponse.statusCode, privacy: .public) on attempt \(attempt, privacy: .public).")
                    try await Task.sleep(nanoseconds: retryDelayNanoseconds(for: attempt))
                    continue
                }

                return (data, httpResponse)
            } catch {
                lastError = error

                guard shouldRetry(error: error, attempt: attempt) else {
                    throw error
                }

                let retryReason = urlError(from: error)?.localizedDescription ?? error.localizedDescription
                logger.warning("Retrying transcription after attempt \(attempt, privacy: .public) failed: \(retryReason, privacy: .public)")
                try await Task.sleep(nanoseconds: retryDelayNanoseconds(for: attempt))
            }
        }

        throw lastError ?? SayItError.invalidResponse
    }

    private func uploadOnce(request: URLRequest, body: Data) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: shortLivedSessionConfiguration())
        defer { session.invalidateAndCancel() }

        var attemptRequest = request
        attemptRequest.timeoutInterval = TranscriptionRetryPolicy.requestTimeout
        attemptRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        attemptRequest.networkServiceType = .responsiveData

        let (data, response) = try await session.upload(for: attemptRequest, from: body)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw SayItError.invalidResponse
        }

        return (data, httpResponse)
    }

    private func shortLivedSessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = TranscriptionRetryPolicy.requestTimeout
        configuration.timeoutIntervalForResource = TranscriptionRetryPolicy.resourceTimeout
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.httpShouldUsePipelining = false
        configuration.allowsExpensiveNetworkAccess = true
        configuration.allowsConstrainedNetworkAccess = true
        return configuration
    }

    private func shouldRetry(error: Error, attempt: Int) -> Bool {
        guard attempt < TranscriptionRetryPolicy.maxAttempts else { return false }
        guard let urlError = urlError(from: error) else { return false }

        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    private func shouldRetry(response: HTTPURLResponse, message: String, attempt: Int) -> Bool {
        guard attempt < TranscriptionRetryPolicy.maxAttempts else { return false }

        switch response.statusCode {
        case 408, 502, 503, 504:
            return true
        default:
            break
        }

        let lowercaseMessage = message.lowercased()
        return lowercaseMessage.contains("timeout") || lowercaseMessage.contains("timed out")
    }

    private func urlError(from error: Error) -> URLError? {
        if let urlError = error as? URLError {
            return urlError
        }

        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return nil }
        return URLError(URLError.Code(rawValue: nsError.code))
    }

    private func retryDelayNanoseconds(for attempt: Int) -> UInt64 {
        let seconds = min(TranscriptionRetryPolicy.maximumRetryDelay, TranscriptionRetryPolicy.baseRetryDelay * Double(attempt))
        return UInt64(seconds * 1_000_000_000)
    }

    private func transcriptionServiceError(data: Data, statusCode: Int) -> TranscriptionServiceError {
        if let decoded = try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data) {
            let message = decoded.error.message
            let code = decoded.error.code ?? ""
            let type = decoded.error.type ?? ""
            logger.error("Transcription service returned HTTP \(statusCode, privacy: .public), type \(type, privacy: .public), code \(code, privacy: .public), message: \(message, privacy: .public)")

            if code == "input_too_large" || message.localizedCaseInsensitiveContains("too large") {
                return TranscriptionServiceError(error: SayItError.transcriptionInputTooLarge, message: message)
            }

            return TranscriptionServiceError(error: SayItError.transcriptionFailed(message), message: message)
        }

        let message = String(data: data, encoding: .utf8) ?? "HTTP \(statusCode)"
        logger.error("Transcription service returned HTTP \(statusCode, privacy: .public), message: \(message, privacy: .public)")
        return TranscriptionServiceError(error: SayItError.transcriptionFailed(message), message: message)
    }

    private func parseTranscriptionResponse(data: Data, response: HTTPURLResponse, responseFormat: String) throws -> TranscriptionResult {
        let contentType = response.value(forHTTPHeaderField: "Content-Type") ?? ""

        if contentType.contains("application/json"),
           let decoded = try? JSONDecoder().decode(OpenAITextResponse.self, from: data) {
            return TranscriptionResult(text: decoded.text, detectedLanguageCode: decoded.language, responseFormat: responseFormat)
        }

        return TranscriptionResult(text: String(data: data, encoding: .utf8) ?? "", detectedLanguageCode: nil, responseFormat: responseFormat)
    }

    private func logMetadata(_ result: TranscriptionResult, request: TranscriptionRequest) {
        logger.info(
            """
            Transcription metadata: backend \(request.backend.rawValue, privacy: .public), requested language \(request.language.apiCode ?? "auto", privacy: .public), detected language \(result.detectedLanguageCode ?? "not returned", privacy: .public), response format \(result.responseFormat, privacy: .public).
            """
        )
    }

    private func responseFormat(for backend: TranscriptionBackend) -> String {
        switch backend {
        case .openAI:
            return "text"
        case .local:
            return "verbose_json"
        }
    }

    private func audioContentType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "m4a":
            return "audio/mp4"
        case "wav":
            return "audio/wav"
        case "mp3", "mpeg", "mpga":
            return "audio/mpeg"
        case "webm":
            return "audio/webm"
        default:
            return "application/octet-stream"
        }
    }
}

private struct OpenAITextResponse: Decodable {
    let text: String
    let language: String?
}

private struct OpenAIErrorResponse: Decodable {
    let error: OpenAIErrorPayload
}

private struct OpenAIErrorPayload: Decodable {
    let message: String
    let type: String?
    let param: String?
    let code: String?
}

private struct TranscriptionServiceError {
    let error: Error
    let message: String
}

private enum TranscriptionRetryPolicy {
    static let maxAttempts = 3
    static let requestTimeout: TimeInterval = 18
    static let resourceTimeout: TimeInterval = 40
    static let baseRetryDelay: TimeInterval = 0.7
    static let maximumRetryDelay: TimeInterval = 2
}

private struct MultipartFormData {
    private let boundary: String
    private var data = Data()

    init(boundary: String) {
        self.boundary = boundary
    }

    func addingField(name: String, value: String) -> MultipartFormData {
        var copy = self
        copy.append("--\(boundary)\r\n")
        copy.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        copy.append("\(value)\r\n")
        return copy
    }

    func addingOptionalField(name: String, value: String?) -> MultipartFormData {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return self
        }

        return addingField(name: name, value: value)
    }

    func addingFile(name: String, filename: String, contentType: String, fileURL: URL) throws -> MultipartFormData {
        var copy = self
        let fileData = try Data(contentsOf: fileURL)
        copy.append("--\(boundary)\r\n")
        copy.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
        copy.append("Content-Type: \(contentType)\r\n\r\n")
        copy.data.append(fileData)
        copy.append("\r\n")
        return copy
    }

    func finalized() -> Data {
        var copy = data
        copy.appendString("--\(boundary)--\r\n")
        return copy
    }

    private mutating func append(_ string: String) {
        data.appendString(string)
    }
}

private extension Data {
    mutating func appendString(_ string: String) {
        append(Data(string.utf8))
    }
}
