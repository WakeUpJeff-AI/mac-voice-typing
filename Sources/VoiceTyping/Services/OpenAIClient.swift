import Foundation

/// Thin HTTP layer for the OpenAI API.
///
/// Responsibilities: attach the bearer token, send multipart / JSON bodies,
/// and translate HTTP failures into `DictationError`. The API key is read at
/// request time via `APIKeyProvider` and is never logged.
///
/// This is the only place the app talks to the network, and the only host
/// it talks to is `baseURL`.
struct OpenAIClient: Sendable {
    var baseURL = URL(string: "https://api.openai.com/v1")!

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["User-Agent": "VoiceTyping/1.0 (macOS)"]
        return URLSession(configuration: config)
    }()

    // MARK: Multipart

    struct MultipartPart {
        var name: String
        var value: Data
        var filename: String? = nil
        var contentType: String? = nil

        static func text(_ name: String, _ value: String) -> MultipartPart {
            MultipartPart(name: name, value: Data(value.utf8))
        }
    }

    func postMultipart(path: String, parts: [MultipartPart], timeout: TimeInterval) async throws -> Data {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        for part in parts {
            body.append("--\(boundary)\r\n")
            var disposition = "Content-Disposition: form-data; name=\"\(part.name)\""
            if let filename = part.filename { disposition += "; filename=\"\(filename)\"" }
            body.append(disposition + "\r\n")
            if let ct = part.contentType { body.append("Content-Type: \(ct)\r\n") }
            body.append("\r\n")
            body.append(part.value)
            body.append("\r\n")
        }
        body.append("--\(boundary)--\r\n")

        var request = try makeRequest(path: path, method: "POST", timeout: timeout)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await perform(request)
    }

    func postJSON(path: String, json: [String: Any], timeout: TimeInterval) async throws -> Data {
        var request = try makeRequest(path: path, method: "POST", timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        return try await perform(request)
    }

    func get(path: String, timeout: TimeInterval) async throws -> Data {
        let request = try makeRequest(path: path, method: "GET", timeout: timeout)
        return try await perform(request)
    }

    // MARK: Internals

    private func makeRequest(path: String, method: String, timeout: TimeInterval) throws -> URLRequest {
        guard let key = APIKeyProvider.resolve().key else { throw DictationError.noAPIKey }
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let started = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            Logger.shared.warn("Network error \(error.code.rawValue): \(error.localizedDescription)")
            switch error.code {
            case .timedOut: throw DictationError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff:
                throw DictationError.networkUnavailable
            case .cancelled: throw DictationError.cancelled
            default: throw DictationError.serverError(status: 0, message: error.localizedDescription)
            }
        }
        guard let http = response as? HTTPURLResponse else { throw DictationError.invalidResponse }
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        Logger.shared.debug("\(request.httpMethod ?? "") \(request.url?.path ?? "") → \(http.statusCode) in \(elapsed) ms")

        if (200..<300).contains(http.statusCode) { return data }
        throw mapHTTPError(status: http.statusCode, data: data)
    }

    private func mapHTTPError(status: Int, data: Data) -> DictationError {
        var message = "Unknown error"
        var code = ""
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any] {
            message = (err["message"] as? String) ?? message
            code = (err["code"] as? String) ?? (err["type"] as? String) ?? ""
        } else if let text = String(data: data, encoding: .utf8), !text.isEmpty {
            message = String(text.prefix(300))
        }
        Logger.shared.warn("OpenAI HTTP \(status) \(code): \(message)")

        switch status {
        case 401:
            return .invalidAPIKey
        case 402:
            return .billingUnavailable(message)
        case 403:
            if code.contains("billing") || message.lowercased().contains("billing") { return .billingUnavailable(message) }
            return .serverError(status: status, message: message)
        case 429:
            if code == "insufficient_quota" || message.lowercased().contains("quota") || message.lowercased().contains("billing") {
                return .billingUnavailable(message)
            }
            return .rateLimited(message)
        default:
            return .serverError(status: status, message: message)
        }
    }
}

private extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}
