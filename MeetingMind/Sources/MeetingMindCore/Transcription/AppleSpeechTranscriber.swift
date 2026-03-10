import Foundation
import Speech
import AVFoundation

// MARK: - AppleSpeechTranscriber
// Wraps SFSpeechRecognizer for streaming on-device transcription.
//
// Key design decisions:
// - requiresOnDeviceRecognition = true ALWAYS (privacy invariant)
// - Handles the 1-minute recognition limit by creating new requests seamlessly
// - Publishes partial results for live display and final results for storage
// - Supports contextual strings (e.g., meeting title, attendee names) for accuracy
// - All processing happens off the main thread

/// A single transcript segment from Apple Speech
struct SpeechSegment: Sendable {
    let id: UUID
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let speaker: AudioSource
    let isFinal: Bool
    let confidence: Float
}

/// Errors specific to Apple Speech transcription
enum AppleSpeechError: LocalizedError {
    case speechRecognitionUnavailable
    case onDeviceRecognitionUnavailable
    case permissionDenied
    case recognitionFailed(underlying: Error)
    case languageNotAvailable(String)
    
    var errorDescription: String? {
        switch self {
        case .speechRecognitionUnavailable:
            return "Speech recognition is not available on this device."
        case .onDeviceRecognitionUnavailable:
            return "On-device speech recognition is not available. Please download the language in System Settings → Keyboard → Dictation."
        case .permissionDenied:
            return "Speech recognition permission was denied. Please grant access in System Settings → Privacy & Security → Speech Recognition."
        case .recognitionFailed(let error):
            return "Speech recognition failed: \(error.localizedDescription)"
        case .languageNotAvailable(let lang):
            return "Speech recognition is not available for \(lang). Please download the language model in System Settings."
        }
    }
}

/// Streaming on-device speech transcription using Apple's SFSpeechRecognizer
actor AppleSpeechTranscriber {
    
    // MARK: - Properties
    
    private var recognizer: SFSpeechRecognizer?
    private var currentRequest: SFSpeechAudioBufferRecognitionRequest?
    private var currentTask: SFSpeechRecognitionTask?
    
    /// Timer tracking for the 1-minute limit
    private var requestStartTime: Date?
    private let maxRequestDuration: TimeInterval = 55 // Restart at 55s to avoid hitting the 60s hard limit
    
    /// Accumulated time offset from previous requests (for continuous timestamps)
    private var timeOffset: TimeInterval = 0
    
    /// Buffer of text from previous requests for continuity
    private var previousRequestText: String = ""
    
    /// Whether transcription is active
    private(set) var isTranscribing = false
    
    /// Contextual strings for improved accuracy
    var contextualStrings: [String] = []
    
    /// The locale to use for recognition
    var locale: Locale = .current
    
    /// Stream continuation for publishing segments
    private var continuation: AsyncStream<SpeechSegment>.Continuation?
    
    /// Recording start time for calculating absolute timestamps
    private var recordingStartTime: Date = Date()
    
    // MARK: - Permission Check
    
    static func checkPermission() async -> Bool {
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }
    
    // MARK: - Public Interface
    
    /// Start transcription and return a stream of speech segments
    func startTranscription() throws -> AsyncStream<SpeechSegment> {
        guard !isTranscribing else {
            Log.transcription.warning("Apple Speech transcriber already active")
            return makeStream()
        }
        
        // Create recognizer for the specified locale
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw AppleSpeechError.speechRecognitionUnavailable
        }
        
        guard recognizer.isAvailable else {
            throw AppleSpeechError.speechRecognitionUnavailable
        }
        
        guard recognizer.supportsOnDeviceRecognition else {
            throw AppleSpeechError.onDeviceRecognitionUnavailable
        }
        
        self.recognizer = recognizer
        self.recordingStartTime = Date()
        self.timeOffset = 0
        self.previousRequestText = ""
        self.isTranscribing = true
        
        let stream = makeStream()
        
        // Start the first recognition request
        try startNewRecognitionRequest()
        
        Log.transcription.info("Apple Speech transcription started")
        
        return stream
    }
    
    /// Feed an audio buffer to the recognizer
    func feedAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard isTranscribing else { return }
        
        // Check if we need to restart due to 1-minute limit
        if let startTime = requestStartTime,
           Date().timeIntervalSince(startTime) >= maxRequestDuration {
            Log.transcription.info("Approaching 1-minute limit — seamlessly restarting recognition")
            restartRecognition()
        }
        
        currentRequest?.append(buffer)
    }
    
    /// Stop transcription
    func stopTranscription() {
        guard isTranscribing else { return }
        
        currentTask?.finish()
        currentRequest?.endAudio()
        currentRequest = nil
        currentTask = nil
        recognizer = nil
        isTranscribing = false
        
        continuation?.finish()
        continuation = nil
        
        Log.transcription.info("Apple Speech transcription stopped")
    }
    
    // MARK: - Private Methods
    
    private func makeStream() -> AsyncStream<SpeechSegment> {
        AsyncStream<SpeechSegment> { [weak self] continuation in
            // Use Task to handle actor isolation
            Task { [weak self] in
                await self?.setContinuation(continuation)
            }
        }
    }
    
    private func setContinuation(_ cont: AsyncStream<SpeechSegment>.Continuation) {
        self.continuation = cont
    }
    
    /// Start a new recognition request (called initially and on 1-minute boundary)
    private func startNewRecognitionRequest() throws {
        guard let recognizer = recognizer else {
            throw AppleSpeechError.speechRecognitionUnavailable
        }
        
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true // PRIVACY: Never send audio to Apple
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        
        // Add contextual strings for improved accuracy
        if !contextualStrings.isEmpty {
            request.contextualStrings = contextualStrings
        }
        
        // Task detection — helps identify action items in speech
        request.taskHint = .dictation
        
        self.currentRequest = request
        self.requestStartTime = Date()
        
        // Start recognition task
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { [weak self] in
                await self?.handleRecognitionResult(result, error: error)
            }
        }
        
        self.currentTask = task
    }
    
    /// Handle recognition results
    private func handleRecognitionResult(_ result: SFSpeechRecognitionResult?, error: Error?) {
        if let error = error {
            // Check if this is a "task finished" error (expected during restart)
            let nsError = error as NSError
            if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 209 {
                // Recognition request was cancelled — this is expected during restart
                return
            }
            
            Log.transcription.error("Recognition error: \(error.localizedDescription)")
            
            // Emit error but don't stop — the recognition might recover
            return
        }
        
        guard let result = result else { return }
        
        let transcription = result.bestTranscription
        let fullText = transcription.formattedString
        
        // Remove overlap with previous request's text
        let newText: String
        if !previousRequestText.isEmpty && fullText.hasPrefix(previousRequestText) {
            newText = String(fullText.dropFirst(previousRequestText.count)).trimmingCharacters(in: .whitespace)
        } else {
            newText = fullText
        }
        
        guard !newText.isEmpty else { return }
        
        // Calculate timestamps
        let segments = transcription.segments
        let startTime: TimeInterval
        let endTime: TimeInterval
        
        if let firstSeg = segments.first, let lastSeg = segments.last {
            startTime = firstSeg.timestamp + timeOffset
            endTime = lastSeg.timestamp + lastSeg.duration + timeOffset
        } else {
            let elapsed = Date().timeIntervalSince(recordingStartTime)
            startTime = elapsed - 1.0
            endTime = elapsed
        }
        
        let confidence: Float = segments.isEmpty ? 0.0 : segments.map(\.confidence).reduce(0, +) / Float(segments.count)
        
        let segment = SpeechSegment(
            id: UUID(),
            text: result.isFinal ? fullText : newText,
            startTime: startTime,
            endTime: endTime,
            speaker: .microphone, // Default — will be overridden by coordinator based on audio source
            isFinal: result.isFinal,
            confidence: confidence
        )
        
        continuation?.yield(segment)
        
        if result.isFinal {
            previousRequestText = fullText
        }
    }
    
    /// Seamlessly restart recognition to avoid the 1-minute limit
    private func restartRecognition() {
        // Save the accumulated text
        if let result = currentTask {
            // End the current request gracefully
            currentRequest?.endAudio()
        }
        
        // Update time offset
        if let startTime = requestStartTime {
            timeOffset += Date().timeIntervalSince(startTime)
        }
        
        currentTask?.cancel()
        currentRequest = nil
        currentTask = nil
        
        // Start a new request
        do {
            try startNewRecognitionRequest()
            Log.transcription.info("Recognition restarted at time offset \(self.timeOffset)s")
        } catch {
            Log.transcription.error("Failed to restart recognition: \(error.localizedDescription)")
            stopTranscription()
        }
    }
}
