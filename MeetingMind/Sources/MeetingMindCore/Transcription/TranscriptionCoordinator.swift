import Foundation
import AVFoundation

// MARK: - TranscriptionCoordinator
// Routes audio from AudioCaptureEngine to the appropriate transcription engine.
// Handles the lifecycle of live (Apple Speech) and batch (Whisper) transcription.
//
// Key design decisions:
// - In live mode: feeds directly to AppleSpeechTranscriber for real-time results
// - In batch mode: accumulates audio samples, then sends to WhisperTranscriber
// - Can switch between modes (e.g., live during recording, batch after)
// - Publishes TranscriptSegment values for the UI and database
// - Source tagging: determines speaker based on which audio source the buffer came from

/// Transcription mode
enum TranscriptionMode: String, Codable, Sendable {
    case appleSpeech = "Apple Speech"   // Free tier, streaming
    case whisper = "Whisper"            // Pro tier, batch post-meeting
}

/// A unified transcript segment from any transcription engine
struct TranscriptEntry: Identifiable, Sendable {
    let id: UUID
    var text: String
    let startTime: TimeInterval
    var endTime: TimeInterval
    let speaker: String // "You" or "Remote"
    var isFinal: Bool
    let engine: TranscriptionMode
    let confidence: Float
}

/// Coordinates transcription from audio capture to transcript output
actor TranscriptionCoordinator {
    
    // MARK: - Properties
    
    /// The Apple Speech transcriber for live mode
    private let appleSpeech = AppleSpeechTranscriber()
    
    /// The Whisper transcriber for batch mode
    private let whisperTranscriber = WhisperTranscriber()
    
    /// Current transcription mode
    private(set) var mode: TranscriptionMode
    
    /// Whether transcription is active
    private(set) var isActive = false
    
    /// Accumulated audio samples for whisper batch processing
    private var accumulatedSamples: [Float] = []
    
    /// Stream continuation for publishing transcript entries
    private var continuation: AsyncStream<TranscriptEntry>.Continuation?
    
    /// Task for consuming Apple Speech results
    private var speechConsumerTask: Task<Void, Never>?
    
    /// Task for consuming audio buffers
    private var audioConsumerTask: Task<Void, Never>?
    
    /// Recording start time for relative timestamps
    private var recordingStartTime: Date = Date()
    
    /// Contextual strings for Apple Speech accuracy
    var contextualStrings: [String] = [] {
        didSet {
            Task {
                await appleSpeech.contextualStrings = contextualStrings
            }
        }
    }
    
    // MARK: - Initialization
    
    init(mode: TranscriptionMode = .appleSpeech) {
        self.mode = mode
    }
    
    // MARK: - Public Interface
    
    /// Start transcription and return a stream of transcript entries
    func startTranscription(
        audioStream: AsyncStream<TaggedAudioBuffer>
    ) throws -> AsyncStream<TranscriptEntry> {
        guard !isActive else {
            Log.transcription.warning("Transcription already active")
            return makeStream()
        }
        
        isActive = true
        recordingStartTime = Date()
        accumulatedSamples = []
        
        let outputStream = makeStream()
        
        // Start the appropriate engine
        switch mode {
        case .appleSpeech:
            try startAppleSpeechMode()
            
        case .whisper:
            // In whisper mode, we just accumulate audio — transcription happens post-recording
            Log.transcription.info("Whisper mode: accumulating audio for post-recording transcription")
        }
        
        // Start consuming the audio stream
        audioConsumerTask = Task { [weak self] in
            for await taggedBuffer in audioStream {
                guard let self = self else { break }
                await self.processAudioBuffer(taggedBuffer)
            }
        }
        
        Log.transcription.info("Transcription coordinator started in \(self.mode.rawValue) mode")
        
        return outputStream
    }
    
    /// Stop transcription
    func stopTranscription() async {
        guard isActive else { return }
        
        // Cancel consumer tasks
        audioConsumerTask?.cancel()
        speechConsumerTask?.cancel()
        audioConsumerTask = nil
        speechConsumerTask = nil
        
        // Stop Apple Speech if active
        await appleSpeech.stopTranscription()
        
        isActive = false
        
        // Finish the output stream
        continuation?.finish()
        continuation = nil
        
        Log.transcription.info("Transcription coordinator stopped")
    }
    
    /// Run whisper transcription on accumulated audio (post-recording)
    func runWhisperTranscription(
        progressHandler: @escaping @Sendable (WhisperProgress) -> Void
    ) async throws -> [TranscriptEntry] {
        guard !accumulatedSamples.isEmpty else {
            Log.transcription.warning("No audio samples accumulated for Whisper transcription")
            return []
        }
        
        // Ensure model is loaded
        if !(await whisperTranscriber.isModelLoaded) {
            let modelName = UserDefaults.standard.string(forKey: BuildConfiguration.UserDefaultsKey.selectedWhisperModel)
                ?? BuildConfiguration.Whisper.bundledModelName
            try await whisperTranscriber.loadModel(name: modelName)
        }
        
        Log.transcription.info("Running Whisper on \(self.accumulatedSamples.count) accumulated samples")
        
        let whisperSegments = try await whisperTranscriber.transcribe(
            samples: accumulatedSamples,
            progressHandler: progressHandler
        )
        
        // Convert WhisperSegments to TranscriptEntries
        let entries = whisperSegments.map { segment in
            TranscriptEntry(
                id: segment.id,
                text: segment.text,
                startTime: segment.startTime,
                endTime: segment.endTime,
                speaker: "Mixed", // Whisper can't distinguish speakers from mixed audio
                isFinal: true,
                engine: .whisper,
                confidence: 1.0
            )
        }
        
        return entries
    }
    
    /// Cancel whisper transcription
    func cancelWhisper() async {
        await whisperTranscriber.cancel()
    }
    
    /// Get accumulated audio duration (for whisper batch mode)
    var accumulatedDuration: TimeInterval {
        Double(accumulatedSamples.count) / BuildConfiguration.Audio.targetSampleRate
    }
    
    // MARK: - Private Methods
    
    private func makeStream() -> AsyncStream<TranscriptEntry> {
        let (stream, continuation) = AsyncStream<TranscriptEntry>.makeStream()
        self.continuation = continuation
        return stream
    }
    
    /// Start Apple Speech live transcription mode
    private func startAppleSpeechMode() throws {
        let speechStream = try appleSpeech.startTranscription()
        
        // Start consuming speech results and converting to TranscriptEntries
        speechConsumerTask = Task { [weak self] in
            for await segment in speechStream {
                guard let self = self else { break }
                
                let entry = TranscriptEntry(
                    id: segment.id,
                    text: segment.text,
                    startTime: segment.startTime,
                    endTime: segment.endTime,
                    speaker: segment.speaker.rawValue,
                    isFinal: segment.isFinal,
                    engine: .appleSpeech,
                    confidence: segment.confidence
                )
                
                await self.emitEntry(entry)
            }
        }
    }
    
    /// Process an incoming audio buffer
    private func processAudioBuffer(_ taggedBuffer: TaggedAudioBuffer) {
        let buffer = taggedBuffer.buffer
        
        // Always accumulate for potential whisper processing
        if let channelData = buffer.floatChannelData?[0] {
            let samples = Array(UnsafeBufferPointer(
                start: channelData,
                count: Int(buffer.frameLength)
            ))
            accumulatedSamples.append(contentsOf: samples)
        }
        
        // In Apple Speech mode, feed mixed audio to the recognizer
        if mode == .appleSpeech && (taggedBuffer.source == .mixed || taggedBuffer.source == .microphone) {
            Task {
                await appleSpeech.feedAudioBuffer(buffer)
            }
        }
    }
    
    /// Emit a transcript entry to the output stream
    private func emitEntry(_ entry: TranscriptEntry) {
        continuation?.yield(entry)
    }
}
