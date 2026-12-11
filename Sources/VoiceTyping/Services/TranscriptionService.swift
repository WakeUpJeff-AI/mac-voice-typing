import Foundation

/// Everything a transcription backend needs to know about one request.
struct TranscriptionRequest {
    var audioFileURL: URL
    var model: String
    var prompt: String?
    /// Single ISO-639-1 code, or nil for auto-detect (all models).
    var language: String?
    /// Possible languages of the audio, e.g. ["zh", "en"] — gpt-transcribe only.
    var languages: [String] = []
    /// Optional keyword hints (newer OpenAI transcription models).
    var keywords: [String]
    var timeout: TimeInterval
}

struct TranscriptionResult {
    var text: String
    var durationSeconds: Double?
}

/// Abstraction over the speech-to-text backend.
///
/// The app talks to OpenAI directly (`OpenAITranscriptionService`). Another
/// speech-to-text service could be added by implementing this protocol.
protocol TranscriptionService: Sendable {
    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult
    /// Cheap connectivity / credential check.
    func testConnection() async throws -> String
}

/// Optional post-processing step (used only when "Clean up transcription" is ON).
protocol TextCleanupService: Sendable {
    func cleanUp(_ text: String, timeout: TimeInterval) async throws -> String
}
