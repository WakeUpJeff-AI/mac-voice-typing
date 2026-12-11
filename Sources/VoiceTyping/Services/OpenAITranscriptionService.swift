import Foundation

/// Speech-to-text via POST /v1/audio/transcriptions.
struct OpenAITranscriptionService: TranscriptionService {
    var client = OpenAIClient()

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        let audioData: Data
        do {
            audioData = try Data(contentsOf: request.audioFileURL)
        } catch {
            throw DictationError.temporaryFile(error.localizedDescription)
        }
        guard audioData.count > 1000 else { throw DictationError.emptyRecording }

        let ext = request.audioFileURL.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "wav": mime = "audio/wav"
        case "m4a": mime = "audio/m4a"
        case "mp3": mime = "audio/mpeg"
        case "flac": mime = "audio/flac"
        default: mime = "application/octet-stream"
        }

        let isGptTranscribe = request.model.hasPrefix("gpt-transcribe")
        let filePart = OpenAIClient.MultipartPart(name: "file", value: audioData, filename: "dictation.\(ext)", contentType: mime)

        // Base request: file + model only. (response_format defaults to json;
        // gpt-transcribe does not list response_format among its parameters.)
        var parts: [OpenAIClient.MultipartPart] = [filePart, .text("model", request.model)]
        if !isGptTranscribe { parts.append(.text("response_format", "json")) }

        var extras: [String] = []
        if let prompt = request.prompt, !prompt.isEmpty {
            parts.append(.text("prompt", prompt)); extras.append("prompt")
        }
        if isGptTranscribe {
            // `languages` replaces `language` for gpt-transcribe — never send both.
            for lang in request.languages { parts.append(.text("languages[]", lang)) }
            if !request.languages.isEmpty { extras.append("languages=\(request.languages.joined(separator: "+"))") }
            for keyword in request.keywords { parts.append(.text("keywords[]", keyword)) }
            if !request.keywords.isEmpty { extras.append("keywords") }
        } else if let language = request.language, !language.isEmpty {
            parts.append(.text("language", language)); extras.append("language")
        }

        Logger.shared.info("Uploading \(audioData.count / 1024) KB (\(ext)) to \(request.model); extra fields: \(extras.isEmpty ? "none (pure audio)" : extras.joined(separator: ", "))")
        let data: Data
        do {
            data = try await client.postMultipart(path: "audio/transcriptions", parts: parts, timeout: request.timeout)
        } catch DictationError.serverError(let status, let message) where status == 400 && !extras.isEmpty {
            // A parameter the model doesn't accept. Fall back to pure audio so the
            // dictation still succeeds, and log what was rejected.
            Logger.shared.warn("OpenAI rejected optional fields (\(extras.joined(separator: ", "))): \(message). Retrying with file + model only.")
            let bare: [OpenAIClient.MultipartPart] = [filePart, .text("model", request.model)]
            data = try await client.postMultipart(path: "audio/transcriptions", parts: bare, timeout: request.timeout)
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = obj["text"] as? String else {
            throw DictationError.invalidResponse
        }
        var duration: Double?
        if let usage = obj["usage"] as? [String: Any] {
            duration = usage["seconds"] as? Double
        }
        if let detected = obj["languages"] as? [[String: Any]] {
            let codes = detected.compactMap { $0["code"] as? String }
            Logger.shared.info("Detected languages: \(codes.isEmpty ? "none" : codes.joined(separator: ", "))")
        }
        return TranscriptionResult(text: text.trimmingCharacters(in: .whitespacesAndNewlines), durationSeconds: duration)
    }

    /// GET /v1/models — validates the key and that the account can reach the API.
    func testConnection() async throws -> String {
        let data = try await client.get(path: "models", timeout: 15)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["data"] as? [[String: Any]] else {
            throw DictationError.invalidResponse
        }
        let ids = models.compactMap { $0["id"] as? String }
        let transcribe = ids.filter { $0.contains("transcribe") || $0 == "whisper-1" }.sorted()
        let list = transcribe.joined(separator: ", ")
        return L("连接正常。这个 key 能用的转写模型：\(list.isEmpty ? "（没有）" : list)",
                 "Connected. Transcription models this key can use: \(list.isEmpty ? "(none)" : list)")
    }
}

/// Lightweight cleanup via chat completions. Only used when the user enables it.
struct OpenAICleanupService: TextCleanupService {
    var client = OpenAIClient()
    var model: String

    func cleanUp(_ text: String, timeout: TimeInterval) async throws -> String {
        let system = """
        You clean up dictated text. Remove obvious filler words (嗯, 呃, 那个, um, uh), false starts and \
        immediate repetitions. Keep the original languages exactly as spoken: never translate. \
        Preserve every technical term, product name, number, filename, path, variable, and code identifier verbatim. \
        Do not add, summarize, or rephrase content. Output only the cleaned text.
        """
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": text]
            ]
        ]
        let data = try await client.postJSON(path: "chat/completions", json: body, timeout: timeout)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw DictationError.invalidResponse
        }
        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? text : cleaned
    }
}
