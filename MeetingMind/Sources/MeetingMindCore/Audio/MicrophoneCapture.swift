import Foundation
import AVFoundation

// MARK: - MicrophoneCapture
// Captures microphone audio using AVAudioEngine.
// Delivers audio buffers resampled to 16kHz mono Float32 for transcription.
//
// Key design decisions:
// - Uses AVAudioEngine's installTap for continuous audio delivery
// - Resampling done via AVAudioConverter on the tap's delivery thread
// - Handles audio device changes (user switches headphones mid-recording)
// - Clean start/stop without engine restart artifacts (click/pop)

/// Errors specific to microphone capture
enum MicrophoneCaptureError: LocalizedError {
    case microphonePermissionDenied
    case noInputDeviceAvailable
    case engineStartFailed(underlying: Error)
    case formatNegotiationFailed
    case audioConversionFailed
    
    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Microphone access is required to capture your voice. Please grant access in System Settings → Privacy & Security → Microphone."
        case .noInputDeviceAvailable:
            return "No microphone input device was found. Please connect a microphone and try again."
        case .engineStartFailed(let error):
            return "Failed to start audio engine: \(error.localizedDescription)"
        case .formatNegotiationFailed:
            return "Failed to negotiate audio format with the microphone."
        case .audioConversionFailed:
            return "Failed to convert microphone audio to the required format."
        }
    }
}

/// Delegate protocol for receiving microphone audio buffers and errors
protocol MicrophoneCaptureDelegate: AnyObject, Sendable {
    func microphoneCapture(_ capture: MicrophoneCapture, didOutputBuffer buffer: AVAudioPCMBuffer, at time: AVAudioTime)
    func microphoneCapture(_ capture: MicrophoneCapture, didEncounterError error: MicrophoneCaptureError)
    func microphoneCaptureDidStop(_ capture: MicrophoneCapture)
}

/// Captures microphone audio using AVAudioEngine
final class MicrophoneCapture: @unchecked Sendable {
    
    // MARK: - Properties
    
    weak var delegate: MicrophoneCaptureDelegate?
    
    private var audioEngine: AVAudioEngine?
    private var audioConverter: AVAudioConverter?
    
    /// Target audio format: 16kHz mono Float32 (Whisper native)
    private let targetFormat: AVAudioFormat
    
    /// Whether capture is currently active
    private(set) var isCapturing = false
    
    /// The selected input device UID (nil = system default)
    var selectedDeviceUID: String?
    
    /// Device change observer
    private var deviceChangeObserver: NSObjectProtocol?
    
    // MARK: - Initialization
    
    init() {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: BuildConfiguration.Audio.targetSampleRate,
            channels: AVAudioChannelCount(BuildConfiguration.Audio.targetChannels),
            interleaved: false
        ) else {
            fatalError("Failed to create target audio format — this indicates a programming error")
        }
        self.targetFormat = format
    }
    
    deinit {
        if let observer = deviceChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        stopCapture()
    }
    
    // MARK: - Permission Check
    
    /// Check microphone permission status
    static func checkPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
    
    // MARK: - Public Interface
    
    /// Start capturing microphone audio
    func startCapture() throws {
        guard !isCapturing else {
            Log.audio.warning("Microphone capture already active, ignoring start request")
            return
        }
        
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        
        // Check that there's an input device available
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            Log.audio.error("No valid input device format available")
            throw MicrophoneCaptureError.noInputDeviceAvailable
        }
        
        Log.audio.info("Microphone input format: \(inputFormat.sampleRate)Hz, \(inputFormat.channelCount)ch")
        
        // Create converter from input format to target format
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            Log.audio.error("Failed to create audio converter from microphone format to target format")
            throw MicrophoneCaptureError.formatNegotiationFailed
        }
        self.audioConverter = converter
        
        // Install tap on input node
        // Buffer size: 4096 frames at input sample rate
        inputNode.installTap(
            onBus: 0,
            bufferSize: BuildConfiguration.Audio.tapBufferSize,
            format: inputFormat
        ) { [weak self] buffer, time in
            self?.processMicrophoneBuffer(buffer, at: time)
        }
        
        // Prepare and start the engine
        engine.prepare()
        
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            Log.audio.error("Failed to start audio engine: \(error.localizedDescription)")
            throw MicrophoneCaptureError.engineStartFailed(underlying: error)
        }
        
        self.audioEngine = engine
        self.isCapturing = true
        
        // Observe audio device changes
        setupDeviceChangeObserver()
        
        Log.audio.info("Microphone capture started successfully")
    }
    
    /// Stop capturing microphone audio
    func stopCapture() {
        guard isCapturing, let engine = audioEngine else {
            return
        }
        
        // Remove tap first to prevent callbacks during shutdown
        engine.inputNode.removeTap(onBus: 0)
        
        // Stop the engine
        engine.stop()
        
        self.audioEngine = nil
        self.audioConverter = nil
        self.isCapturing = false
        
        Log.audio.info("Microphone capture stopped")
    }
    
    // MARK: - Audio Processing
    
    /// Process a buffer from the microphone tap and convert to target format
    private func processMicrophoneBuffer(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard let converter = audioConverter else { return }
        
        // Calculate output frame count based on sample rate ratio
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        
        guard outputFrameCount > 0 else { return }
        
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCount) else {
            Log.audio.error("Failed to create output PCM buffer for microphone conversion")
            return
        }
        
        var conversionError: NSError?
        var inputConsumed = false
        
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputConsumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        
        let status = converter.convert(to: outputBuffer, error: &conversionError, withInputFrom: inputBlock)
        
        switch status {
        case .haveData, .inputRanDry:
            if outputBuffer.frameLength > 0 {
                // Create a corrected audio time for the output sample rate
                let outputTime = AVAudioTime(
                    sampleTime: AVAudioFramePosition(Double(time.sampleTime) * ratio),
                    atRate: targetFormat.sampleRate
                )
                delegate?.microphoneCapture(self, didOutputBuffer: outputBuffer, at: outputTime)
            }
        case .error:
            if let error = conversionError {
                Log.audio.error("Microphone audio conversion error: \(error.localizedDescription)")
            }
            delegate?.microphoneCapture(self, didEncounterError: .audioConversionFailed)
        case .endOfStream:
            break
        @unknown default:
            break
        }
    }
    
    // MARK: - Device Change Handling
    
    private func setupDeviceChangeObserver() {
        // On macOS, listen for audio device configuration changes
        deviceChangeObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: nil
        ) { [weak self] _ in
            self?.handleDeviceChange()
        }
    }
    
    private func handleDeviceChange() {
        Log.audio.warning("Audio device configuration changed — attempting to restart microphone capture")
        
        guard isCapturing else { return }
        
        // Stop current capture
        stopCapture()
        
        // Attempt to restart after a brief delay to let the system settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            do {
                try self.startCapture()
                Log.audio.info("Microphone capture restarted after device change")
            } catch {
                Log.audio.error("Failed to restart microphone capture after device change: \(error.localizedDescription)")
                self.delegate?.microphoneCaptureDidStop(self)
            }
        }
    }
    
    // MARK: - Available Devices
    
    /// List available audio input devices
    static func availableInputDevices() -> [AVCaptureDevice] {
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInMicrophone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return discoverySession.devices
    }
}
