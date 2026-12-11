import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio

/// Records from the microphone into a 16 kHz mono 16-bit WAV file.
///
/// Capture uses a HAL audio unit with **input only**: output is disabled, so
/// recording never opens a stream on the speakers. (AVAudioEngine always runs
/// the default output device too, which can wake powered USB speakers and
/// make their amplifier hiss even while muted.)
///
/// The unit runs only between `start()` and `stop()`; nothing is captured
/// while idle. 16 kHz mono keeps uploads small (~32 KB per second) while
/// being more than enough for speech recognition.
@MainActor
final class AudioRecorder: ObservableObject {
    /// 0…1 smoothed input level for the overlay / settings meter.
    @Published private(set) var level: Float = 0
    @Published private(set) var isRecording = false

    private var capture: InputCapture?
    private var currentURL: URL?
    private var startTime: Date?
    private var framesWritten: AVAudioFrameCount = 0

    static let sampleRate: Double = 16_000

    private static let tempDirectory: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(AppInfo.folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Starts recording. Throws a `DictationError` if the microphone can't be opened.
    func start(preferredDeviceUID: String) throws {
        if isRecording { return }

        let device = AudioDeviceManager.device(withUID: preferredDeviceUID) ?? AudioDeviceManager.defaultInputDevice()
        guard let device else { throw DictationError.noMicrophone }

        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: AudioRecorder.sampleRate, channels: 1, interleaved: true) else {
            throw DictationError.audioEngine("Could not create output format")
        }

        let url = AudioRecorder.tempDirectory.appendingPathComponent("dictation-\(UUID().uuidString).wav")
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forWriting: url, settings: outFormat.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        } catch {
            throw DictationError.temporaryFile(error.localizedDescription)
        }

        let capture: InputCapture
        do {
            capture = try InputCapture(deviceID: device.id)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        let inputFormat = capture.format
        guard let converter = AVAudioConverter(from: inputFormat, to: outFormat) else {
            capture.dispose()
            try? FileManager.default.removeItem(at: url)
            throw DictationError.audioEngine("Could not create audio converter")
        }

        let ratio = AudioRecorder.sampleRate / inputFormat.sampleRate
        // Runs on the capture's serial queue (not the real-time audio thread).
        capture.onBuffer = { [weak self] buffer in
            let rms = AudioRecorder.rms(of: buffer)
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            var consumed = false
            var convError: NSError?
            let status = converter.convert(to: out, error: &convError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }
            if status == .error {
                Logger.shared.warn("Audio conversion error: \(convError?.localizedDescription ?? "unknown")")
                return
            }
            if out.frameLength > 0 {
                do { try file.write(from: out) } catch {
                    Logger.shared.warn("Audio write error: \(error.localizedDescription)")
                }
            }
            let frames = out.frameLength
            Task { @MainActor in
                guard let self else { return }
                self.framesWritten += frames
                // Smooth the meter: fast attack, slower release.
                let target = min(1, rms * 8)
                self.level = target > self.level ? target : self.level * 0.8 + target * 0.2
            }
        }

        self.framesWritten = 0
        do {
            try capture.start()
        } catch {
            capture.dispose()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        self.capture = capture
        self.currentURL = url
        startTime = Date()
        isRecording = true
        Logger.shared.info("Recording started from \(device.name), input only (\(Int(inputFormat.sampleRate)) Hz, \(inputFormat.channelCount) ch → 16 kHz mono WAV)")
    }

    /// Stops recording and returns the WAV file URL and duration.
    @discardableResult
    func stop() -> (url: URL, duration: TimeInterval)? {
        guard isRecording, let capture, let url = currentURL else { return nil }
        // Stops the unit, drains pending writes and releases the file
        // (closing the AVAudioFile flushes the WAV header).
        capture.dispose()
        let duration = Date().timeIntervalSince(startTime ?? Date())
        self.capture = nil
        currentURL = nil
        startTime = nil
        isRecording = false
        level = 0
        Logger.shared.info(String(format: "Recording stopped: %.2f s, %d frames", duration, framesWritten))
        return (url, duration)
    }

    /// Stops and discards the current recording.
    func cancel() {
        if let result = stop() {
            try? FileManager.default.removeItem(at: result.url)
        }
    }

    /// Deletes any leftover temporary recordings (e.g. after a crash).
    static func purgeTemporaryFiles() {
        let dir = tempDirectory
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items where item.pathExtension == "wav" {
            try? FileManager.default.removeItem(at: item)
        }
    }

    nonisolated static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        let samples = data[0]
        for i in 0..<n { sum += samples[i] * samples[i] }
        return sqrtf(sum / Float(n))
    }
}

/// An input-only HAL audio unit bound to one capture device.
/// Delivers float32 non-interleaved buffers at the device's own sample rate.
final class InputCapture: @unchecked Sendable {
    let format: AVAudioFormat
    /// Called on `queue` with each captured buffer.
    var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?

    private var unit: AudioUnit?
    private let queue = DispatchQueue(label: AppInfo.bundleID + ".capture")
    private var running = false

    private static let inputBus: AudioUnitElement = 1
    private static let outputBus: AudioUnitElement = 0

    init(deviceID: AudioDeviceID) throws {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else {
            throw DictationError.audioEngine("HAL audio unit not available")
        }
        var maybeUnit: AudioUnit?
        try InputCapture.check(AudioComponentInstanceNew(comp, &maybeUnit), "create audio unit")
        guard let unit = maybeUnit else { throw DictationError.audioEngine("Could not create audio unit") }

        let fmt: AVAudioFormat
        do {
            // Input on, output off: the speakers are never touched.
            var on: UInt32 = 1, off: UInt32 = 0
            try InputCapture.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input,
                                                        InputCapture.inputBus, &on, UInt32(MemoryLayout<UInt32>.size)), "enable input")
            try InputCapture.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output,
                                                        InputCapture.outputBus, &off, UInt32(MemoryLayout<UInt32>.size)), "disable output")
            var dev = deviceID
            try InputCapture.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                                        0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size)), "select input device")

            // The device's own format (sample rate / channel count) on the input side.
            var hw = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try InputCapture.check(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                                                        InputCapture.inputBus, &hw, &size), "read device format")
            guard hw.mSampleRate > 0, hw.mChannelsPerFrame > 0,
                  let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hw.mSampleRate,
                                        channels: AVAudioChannelCount(hw.mChannelsPerFrame), interleaved: false) else {
                throw DictationError.noMicrophone
            }
            fmt = f
            var client = fmt.streamDescription.pointee
            try InputCapture.check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output,
                                                        InputCapture.inputBus, &client, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)), "set capture format")
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
        self.unit = unit
        self.format = fmt

        do {
            var callback = AURenderCallbackStruct(inputProc: InputCapture.inputProc,
                                                  inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            try InputCapture.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global,
                                                        0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "set input callback")
            try InputCapture.check(AudioUnitInitialize(unit), "initialize audio unit")
        } catch {
            AudioComponentInstanceDispose(unit)
            self.unit = nil
            throw error
        }
    }

    func start() throws {
        guard let unit else { throw DictationError.audioEngine("Audio unit already disposed") }
        try InputCapture.check(AudioOutputUnitStart(unit), "start microphone")
        running = true
    }

    /// Stops capture, waits for queued buffers to be written, and frees the unit.
    func dispose() {
        guard let unit else { return }
        if running { AudioOutputUnitStop(unit) }
        running = false
        queue.sync {}               // drain pending writes
        onBuffer = nil              // releases the file / converter
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
    }

    deinit { dispose() }

    private static let inputProc: AURenderCallback = { refCon, flags, timeStamp, busNumber, frameCount, _ in
        let me = Unmanaged<InputCapture>.fromOpaque(refCon).takeUnretainedValue()
        guard let unit = me.unit,
              let buffer = AVAudioPCMBuffer(pcmFormat: me.format, frameCapacity: frameCount) else { return noErr }
        buffer.frameLength = frameCount
        let status = AudioUnitRender(unit, flags, timeStamp, busNumber, frameCount, buffer.mutableAudioBufferList)
        guard status == noErr else { return status }
        me.queue.async { me.onBuffer?(buffer) }
        return noErr
    }

    private static func check(_ status: OSStatus, _ what: String) throws {
        guard status == noErr else {
            throw DictationError.audioEngine("Could not \(what) (status \(status))")
        }
    }
}
