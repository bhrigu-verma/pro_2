import Foundation
import AVFoundation
import ScreenCaptureKit

// MARK: - AudioCaptureEngine
// The master audio coordinator that owns both capture sources (system + microphone),
// mixes them, and publishes the result via AsyncStream.
//
// This is the single entry point for the recording pipeline. Callers only interact
// with this class — never directly with SystemAudioCapture or MicrophoneCapture.
//
// Key design decisions:
// - AsyncStream<TaggedAudioBuffer> for modern Swift Concurrency consumption
// - Handles all permission checks before starting
// - Gracefully degrades: if one source fails, continues with the other
// - Device change handling is delegated to MicrophoneCapture
// - The file writer is optional — controlled by user preference

/// Overall capture state
enum CaptureState: Sendable {
    case idle
    case starting
    case capturing(systemAudio: Bool, microphone: Bool)
    case stopping
    case failed(Error)
    
    var isActive: Bool {
        if case .capturing = self { return true }
        return false
    }
    
    var description: String {
        switch self {
        case .idle: return "Idle"
        case .starting: return "Starting..."
        case .capturing(let sys, let mic):
            if sys && mic { return "Recording (System + Mic)" }
            if sys { return "Recording (System Audio Only)" }
            if mic { return "Recording (Microphone Only)" }
            return "Recording (No Audio Source)"
        case .stopping: return "Stopping..."
        case .failed(let error): return "Failed: \(error.localizedDescription)"
        }
    }
}

/// The master audio capture coordinator
final class AudioCaptureEngine: @unchecked Sendable {
    
    // MARK: - Properties
    
    /// Current capture state
    private(set) var state: CaptureState = .idle
    
    /// The system audio capture source
    private let systemCapture = SystemAudioCapture()
    
    /// The microphone capture source
    private let microphoneCapture = MicrophoneCapture()
    
    /// The audio mixer
    private let mixer = AudioMixer()
    
    /// Optional file writer (if user wants audio saved)
    private var fileWriter: AudioFileWriter?
    
    /// AsyncStream continuation for publishing tagged buffers
    private var streamContinuation: AsyncStream<TaggedAudioBuffer>.Continuation?
    
    /// Whether to save audio to file
    var saveAudioToFile: Bool = false
    
    /// The meeting ID for the current recording (used for file naming)
    private var currentMeetingID: UUID?
    
    /// The URL of the audio file being written (if any)
    private(set) var currentAudioFileURL: URL?
    
    /// State change callback
    var onStateChange: ((CaptureState) -> Void)?
    
    // MARK: - Initialization
    
    init() {
        systemCapture.delegate = self
        microphoneCapture.delegate = self
        mixer.delegate = self
    }
    
    // MARK: - Public Interface
    
    /// Start capturing audio and return an AsyncStream of tagged audio buffers
    /// The stream includes buffers tagged with their source (system/microphone/mixed)
    func startCapture(meetingID: UUID) async throws -> AsyncStream<TaggedAudioBuffer> {
        guard !state.isActive else {
            Log.audio.warning("Capture engine already active")
            // Return a new stream connected to the existing continuation
            return makeStream()
        }
        
        updateState(.starting)
        self.currentMeetingID = meetingID
        
        // Create the output stream
        let stream = makeStream()
        
        var hasSystemAudio = false
        var hasMicrophone = false
        
        // Start system audio capture (non-blocking if permission denied)
        do {
            try await systemCapture.startCapture()
            hasSystemAudio = true
            Log.audio.info("System audio capture started")
        } catch {
            Log.audio.warning("System audio unavailable (continuing with microphone only): \(error.localizedDescription)")
        }
        
        // Start microphone capture (non-blocking if permission denied)
        let micPermission = await MicrophoneCapture.checkPermission()
        if micPermission {
            do {
                try microphoneCapture.startCapture()
                hasMicrophone = true
                Log.audio.info("Microphone capture started")
            } catch {
                Log.audio.warning("Microphone unavailable (continuing with system audio only): \(error.localizedDescription)")
            }
        } else {
            Log.audio.warning("Microphone permission denied — continuing with system audio only")
        }
        
        // At least one source must be available
        guard hasSystemAudio || hasMicrophone else {
            let error = NSError(
                domain: "AudioCaptureEngine",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No audio source available. Please grant Microphone or Screen Recording permission."]
            )
            updateState(.failed(error))
            streamContinuation?.finish()
            throw error
        }
        
        // Start the mixer
        mixer.start()
        
        // Start file writer if enabled
        if saveAudioToFile {
            let writer = AudioFileWriter()
            do {
                let fileURL = try await writer.startWriting(meetingID: meetingID)
                self.fileWriter = writer
                self.currentAudioFileURL = fileURL
                Log.audio.info("Audio file writer started: \(fileURL.lastPathComponent)")
            } catch {
                Log.audio.warning("Failed to start audio file writer (non-fatal): \(error.localizedDescription)")
                // Non-fatal — we can still capture and transcribe without saving to file
            }
        }
        
        updateState(.capturing(systemAudio: hasSystemAudio, microphone: hasMicrophone))
        
        return stream
    }
    
    /// Stop all audio capture and finalize
    func stopCapture() async -> URL? {
        guard state.isActive else {
            Log.audio.warning("Capture engine not active, ignoring stop request")
            return nil
        }
        
        updateState(.stopping)
        
        // Stop sources
        await systemCapture.stopCapture()
        microphoneCapture.stopCapture()
        
        // Stop mixer
        mixer.stop()
        
        // Finalize file writer
        var audioFileURL: URL?
        if let writer = fileWriter {
            do {
                audioFileURL = try await writer.stopWriting()
            } catch {
                Log.audio.error("Failed to finalize audio file: \(error.localizedDescription)")
            }
        }
        
        // Close the stream
        streamContinuation?.finish()
        streamContinuation = nil
        
        self.fileWriter = nil
        self.currentMeetingID = nil
        
        updateState(.idle)
        
        Log.audio.info("Audio capture engine stopped completely")
        
        return audioFileURL ?? currentAudioFileURL
    }
    
    /// Cancel recording and delete any audio file
    func cancelCapture() async {
        guard state.isActive else { return }
        
        await systemCapture.stopCapture()
        microphoneCapture.stopCapture()
        mixer.stop()
        
        if let writer = fileWriter {
            await writer.deleteCurrentFile()
        }
        
        streamContinuation?.finish()
        streamContinuation = nil
        
        fileWriter = nil
        currentMeetingID = nil
        currentAudioFileURL = nil
        
        updateState(.idle)
        
        Log.audio.info("Audio capture cancelled and cleaned up")
    }
    
    // MARK: - Private Helpers
    
    private func makeStream() -> AsyncStream<TaggedAudioBuffer> {
        AsyncStream<TaggedAudioBuffer> { [weak self] continuation in
            self?.streamContinuation = continuation
            
            continuation.onTermination = { @Sendable _ in
                Log.audio.debug("Audio buffer stream terminated")
            }
        }
    }
    
    private func updateState(_ newState: CaptureState) {
        state = newState
        Log.audio.info("Capture state: \(newState.description)")
        onStateChange?(newState)
    }
}

// MARK: - SystemAudioCaptureDelegate

extension AudioCaptureEngine: SystemAudioCaptureDelegate {
    func systemAudioCapture(_ capture: SystemAudioCapture, didOutputBuffer buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        mixer.feedSystemAudio(buffer, at: time)
    }
    
    func systemAudioCapture(_ capture: SystemAudioCapture, didEncounterError error: SystemAudioCaptureError) {
        Log.audio.error("System audio error: \(error.localizedDescription)")
        // Non-fatal for the overall engine — we may still have microphone
    }
    
    func systemAudioCaptureDidStop(_ capture: SystemAudioCapture) {
        Log.audio.warning("System audio capture stopped unexpectedly")
        
        // Update state to reflect loss of system audio
        if case .capturing(_, let mic) = state {
            if mic {
                updateState(.capturing(systemAudio: false, microphone: true))
            } else {
                // Both sources gone
                Log.audio.error("All audio sources lost — recording may be incomplete")
            }
        }
    }
}

// MARK: - MicrophoneCaptureDelegate

extension AudioCaptureEngine: MicrophoneCaptureDelegate {
    func microphoneCapture(_ capture: MicrophoneCapture, didOutputBuffer buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        mixer.feedMicrophoneAudio(buffer, at: time)
    }
    
    func microphoneCapture(_ capture: MicrophoneCapture, didEncounterError error: MicrophoneCaptureError) {
        Log.audio.error("Microphone error: \(error.localizedDescription)")
    }
    
    func microphoneCaptureDidStop(_ capture: MicrophoneCapture) {
        Log.audio.warning("Microphone capture stopped unexpectedly")
        
        if case .capturing(let sys, _) = state {
            if sys {
                updateState(.capturing(systemAudio: true, microphone: false))
            } else {
                Log.audio.error("All audio sources lost")
            }
        }
    }
}

// MARK: - AudioMixerDelegate

extension AudioCaptureEngine: AudioMixerDelegate {
    func audioMixer(_ mixer: AudioMixer, didProduceBuffer taggedBuffer: TaggedAudioBuffer) {
        // Publish to the async stream for transcription
        streamContinuation?.yield(taggedBuffer)
        
        // Write mixed audio to file if recording
        if taggedBuffer.source == .mixed, let writer = fileWriter {
            Task {
                await writer.writeBuffer(taggedBuffer.buffer)
            }
        }
    }
}
