import Foundation

final class TranscriptionClient {
    func transcribe(_ transcriptionRequest: TranscriptionRequest) async throws -> String {
        if transcriptionRequest.backend == .openAI {
            let key = transcriptionRequest.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !key.isEmpty else {
                throw SayItError.missingOpenAIKey
            }
        }

        var request = URLRequest(url: transcriptionRequest.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 120

        if let apiKey = transcriptionRequest.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let body = try MultipartFormData(boundary: boundary)
            .addingField(name: "model", value: transcriptionRequest.model.isEmpty ? "whisper-1" : transcriptionRequest.model)
            .addingOptionalField(name: "language", value: transcriptionRequest.language.apiCode)
            .addingOptionalField(name: "prompt", value: transcriptionRequest.prompt.isEmpty ? nil : transcriptionRequest.prompt)
            .addingField(name: "response_format", value: "text")
            .addingFile(
                name: "file",
                filename: transcriptionRequest.audioURL.lastPathComponent,
                contentType: "audio/wav",
                fileURL: transcriptionRequest.audioURL
            )
            .finalized()

        let (data, response) = try await URLSession.shared.upload(for: request, from: body)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw SayItError.invalidResponse
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw SayItError.transcriptionFailed(message)
        }

        return try parseTranscriptionResponse(data: data, response: httpResponse)
    }

    private func parseTranscriptionResponse(data: Data, response: HTTPURLResponse) throws -> String {
        let contentType = response.value(forHTTPHeaderField: "Content-Type") ?? ""

        if contentType.contains("application/json"),
           let decoded = try? JSONDecoder().decode(OpenAITextResponse.self, from: data) {
            return decoded.text
        }

        return String(data: data, encoding: .utf8) ?? ""
    }
}

private struct OpenAITextResponse: Decodable {
    let text: String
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
