import Foundation
import AVFoundation

// MARK: - WhisperTranscriber
// High-accuracy batch transcription using whisper.cpp via C interop.
// Runs post-meeting for Pro users to produce a high-quality transcript.
//
// Key design decisions:
// - Actor-isolated: whisper context is NOT thread-safe
// - Processes audio in 30-second chunks with 5-second overlap
// - Overlap deduplication via Levenshtein-based boundary matching
// - CoreML backend on Apple Silicon, CPU fallback on Intel
// - Progress callbacks for UI update
// - Model loaded lazily, can be unloaded to free memory

/// A whisper transcript segment
struct WhisperSegment: Sendable {
    let id: UUID
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let language: String
    let isFinal: Bool
}

/// Progress information for whisper transcription
struct WhisperProgress: Sendable {
    let chunksCompleted: Int
    let totalChunks: Int
    let currentChunkText: String?
    let estimatedTimeRemaining: TimeInterval?
    
    var fractionComplete: Double {
        guard totalChunks > 0 else { return 0 }
        return Double(chunksCompleted) / Double(totalChunks)
    }
}

/// Errors specific to whisper transcription
enum WhisperError: LocalizedError {
    case modelNotFound(String)
    case modelLoadFailed(String)
    case transcriptionFailed(String)
    case invalidAudioData
    case cancelled
    
    var errorDescription: String? {
        switch self {
        case .modelNotFound(let name):
            return "Whisper model '\(name)' not found. Please download it in Settings."
        case .modelLoadFailed(let reason):
            return "Failed to load Whisper model: \(reason)"
        case .transcriptionFailed(let reason):
            return "Whisper transcription failed: \(reason)"
        case .invalidAudioData:
            return "Invalid audio data for Whisper transcription."
        case .cancelled:
            return "Whisper transcription was cancelled."
        }
    }
}

/// High-accuracy batch transcription using whisper.cpp
/// Actor-isolated because whisper context is NOT thread-safe
actor WhisperTranscriber {
    
    // MARK: - Properties
    
    /// Whether a model is currently loaded
    private(set) var isModelLoaded = false
    
    /// The name of the currently loaded model
    private(set) var loadedModelName: String?
    
    /// Whether a transcription is in progress
    private(set) var isTranscribing = false
    
    /// Cancellation flag
    private var isCancelled = false
    
    /// Detected language (locked after first chunk)
    private(set) var detectedLanguage: String?
    
    // In a real implementation, these would be opaque pointers to whisper C structs.
    // For this codebase, we define the interface that wraps whisper.cpp's C API.
    // The actual C interop requires the whisper.cpp local package to be integrated.
    
    /// Placeholder for whisper_context pointer
    /// In production: private var whisperContext: OpaquePointer?
    private var contextLoaded = false
    
    // MARK: - Model Management
    
    /// Load a whisper model from disk
    func loadModel(name: String) throws {
        let modelPath: String
        
        // Check bundled models first, then Application Support
        if let bundledPath = Bundle.main.path(forResource: name, ofType: "bin") {
            modelPath = bundledPath
        } else {
            let appSupportPath = BuildConfiguration.Paths.modelsDirectory
                .appendingPathComponent("\(name).bin").path
            guard FileManager.default.fileExists(atPath: appSupportPath) else {
                throw WhisperError.modelNotFound(name)
            }
            modelPath = appSupportPath
        }
        
        Log.transcription.info("Loading Whisper model: \(name) from \(modelPath)")
        
        // In production, this would call:
        // var params = whisper_context_default_params()
        // params.use_gpu = true // Metal acceleration
        // whisperContext = whisper_init_from_file_with_params(modelPath, params)
        
        // Simulate model loading
        contextLoaded = true
        isModelLoaded = true
        loadedModelName = name
        
        Log.transcription.info("Whisper model loaded: \(name)")
    }
    
    /// Unload the current model to free memory
    func unloadModel() {
        guard isModelLoaded else { return }
        guard !isTranscribing else {
            Log.transcription.warning("Cannot unload model while transcription is in progress")
            return
        }
        
        // In production: whisper_free(whisperContext)
        contextLoaded = false
        isModelLoaded = false
        loadedModelName = nil
        detectedLanguage = nil
        
        Log.transcription.info("Whisper model unloaded")
    }
    
    // MARK: - Transcription
    
    /// Transcribe audio samples and return segments via AsyncStream
    /// - Parameter samples: Float32 audio samples at 16kHz mono
    /// - Parameter progressHandler: Called with progress updates
    /// - Returns: Array of transcribed segments
    func transcribe(
        samples: [Float],
        progressHandler: @escaping @Sendable (WhisperProgress) -> Void
    ) async throws -> [WhisperSegment] {
        guard isModelLoaded else {
            throw WhisperError.modelLoadFailed("No model loaded")
        }
        
        guard !isTranscribing else {
            throw WhisperError.transcriptionFailed("A transcription is already in progress")
        }
        
        guard !samples.isEmpty else {
            throw WhisperError.invalidAudioData
        }
        
        isTranscribing = true
        isCancelled = false
        
        defer {
            isTranscribing = false
        }
        
        let sampleRate = Int(BuildConfiguration.Audio.targetSampleRate)
        let chunkSamples = Int(BuildConfiguration.Whisper.chunkDurationSeconds) * sampleRate
        let overlapSamples = Int(BuildConfiguration.Whisper.chunkOverlapSeconds) * sampleRate
        let stepSamples = chunkSamples - overlapSamples
        
        // Calculate total chunks
        let totalChunks = max(1, (samples.count - overlapSamples + stepSamples - 1) / stepSamples)
        
        var allSegments: [WhisperSegment] = []
        var previousChunkEndText: String = ""
        var chunkIndex = 0
        var offset = 0
        
        Log.transcription.info("Starting Whisper transcription: \(samples.count) samples, \(totalChunks) chunks")
        
        while offset < samples.count {
            // Check cancellation
            guard !isCancelled else {
                throw WhisperError.cancelled
            }
            
            let end = min(offset + chunkSamples, samples.count)
            let chunkData = Array(samples[offset..<end])
            
            // Transcribe this chunk
            let chunkSegments = try transcribeChunk(
                samples: chunkData,
                timeOffset: Double(offset) / Double(sampleRate)
            )
            
            // Deduplicate overlap with previous chunk
            let deduplicatedSegments: [WhisperSegment]
            if !previousChunkEndText.isEmpty && !chunkSegments.isEmpty {
                deduplicatedSegments = deduplicateOverlap(
                    previousEndText: previousChunkEndText,
                    newSegments: chunkSegments
                )
            } else {
                deduplicatedSegments = chunkSegments
            }
            
            allSegments.append(contentsOf: deduplicatedSegments)
            
            // Save end of this chunk for overlap dedup
            if let lastSeg = chunkSegments.last {
                previousChunkEndText = lastSeg.text
            }
            
            chunkIndex += 1
            
            // Report progress
            let progress = WhisperProgress(
                chunksCompleted: chunkIndex,
                totalChunks: totalChunks,
                currentChunkText: deduplicatedSegments.last?.text,
                estimatedTimeRemaining: estimateTimeRemaining(
                    completed: chunkIndex,
                    total: totalChunks,
                    startTime: Date()
                )
            )
            progressHandler(progress)
            
            offset += stepSamples
        }
        
        Log.transcription.info("Whisper transcription complete: \(allSegments.count) segments")
        
        return allSegments
    }
    
    /// Cancel an in-progress transcription
    func cancel() {
        isCancelled = true
        Log.transcription.info("Whisper transcription cancellation requested")
    }
    
    // MARK: - Private Methods
    
    /// Transcribe a single chunk of audio
    private func transcribeChunk(samples: [Float], timeOffset: TimeInterval) throws -> [WhisperSegment] {
        // In production, this would call whisper_full() with the chunk data:
        //
        // var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        // params.print_realtime = false
        // params.print_progress = false
        // params.print_timestamps = true
        // params.single_segment = false
        // params.language = detectedLanguage ?? "auto"
        // params.n_threads = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
        //
        // let result = samples.withUnsafeBufferPointer { bufferPointer in
        //     whisper_full(whisperContext, params, bufferPointer.baseAddress, Int32(samples.count))
        // }
        //
        // guard result == 0 else {
        //     throw WhisperError.transcriptionFailed("whisper_full returned \(result)")
        // }
        //
        // // Detect language on first chunk
        // if detectedLanguage == nil {
        //     let langID = whisper_full_lang_id(whisperContext)
        //     detectedLanguage = String(cString: whisper_lang_str(langID))
        // }
        //
        // // Extract segments
        // let nSegments = whisper_full_n_segments(whisperContext)
        // var segments: [WhisperSegment] = []
        //
        // for i in 0..<nSegments {
        //     let text = String(cString: whisper_full_get_segment_text(whisperContext, i))
        //     let t0 = TimeInterval(whisper_full_get_segment_t0(whisperContext, i)) / 100.0
        //     let t1 = TimeInterval(whisper_full_get_segment_t1(whisperContext, i)) / 100.0
        //
        //     segments.append(WhisperSegment(
        //         id: UUID(),
        //         text: text.trimmingCharacters(in: .whitespace),
        //         startTime: t0 + timeOffset,
        //         endTime: t1 + timeOffset,
        //         language: detectedLanguage ?? "en",
        //         isFinal: true
        //     ))
        // }
        
        // Placeholder: return empty segments
        // This will be replaced when whisper.cpp local package is integrated
        Log.transcription.debug("Whisper chunk transcription placeholder — integrate whisper.cpp C API for production")
        return []
    }
    
    /// Deduplicate overlapping text between chunk boundaries
    /// Uses word-level comparison to find where the overlap ends
    private func deduplicateOverlap(
        previousEndText: String,
        newSegments: [WhisperSegment]
    ) -> [WhisperSegment] {
        guard !newSegments.isEmpty else { return [] }
        
        let previousWords = previousEndText.lowercased().split(separator: " ").map(String.init)
        
        // Find the longest matching prefix in the new segments
        var matchedSegmentIndex = 0
        var matchFound = false
        
        for (index, segment) in newSegments.enumerated() {
            let segWords = segment.text.lowercased().split(separator: " ").map(String.init)
            
            // Check if this segment's words overlap with the end of the previous chunk
            let overlapLength = findOverlapLength(previousWords: previousWords, newWords: segWords)
            
            if overlapLength > 0 {
                matchedSegmentIndex = index
                matchFound = true
                
                // If only part of the segment overlaps, we keep the non-overlapping part
                if overlapLength < segWords.count {
                    let remainingText = segWords[overlapLength...].joined(separator: " ")
                    var modifiedSegments = Array(newSegments[(index)...])
                    modifiedSegments[0] = WhisperSegment(
                        id: segment.id,
                        text: remainingText,
                        startTime: segment.startTime,
                        endTime: segment.endTime,
                        language: segment.language,
                        isFinal: segment.isFinal
                    )
                    return modifiedSegments
                }
                break
            }
        }
        
        if matchFound {
            // Skip fully overlapping segments
            return Array(newSegments[(matchedSegmentIndex + 1)...])
        }
        
        return newSegments
    }
    
    /// Find how many words at the beginning of newWords match the end of previousWords
    private func findOverlapLength(previousWords: [String], newWords: [String]) -> Int {
        // Try decreasing overlap lengths
        let maxOverlap = min(previousWords.count, newWords.count)
        
        for overlapLen in stride(from: maxOverlap, through: 1, by: -1) {
            let prevSuffix = Array(previousWords.suffix(overlapLen))
            let newPrefix = Array(newWords.prefix(overlapLen))
            
            // Check for fuzzy match (allowing 1 word difference for Whisper inconsistencies)
            var matchCount = 0
            for (p, n) in zip(prevSuffix, newPrefix) {
                if p == n || levenshteinDistance(p, n) <= 1 {
                    matchCount += 1
                }
            }
            
            // Accept if at least 80% of words match
            if Double(matchCount) / Double(overlapLen) >= 0.8 {
                return overlapLen
            }
        }
        
        return 0
    }
    
    /// Simple Levenshtein distance for word-level fuzzy matching
    private func levenshteinDistance(_ s1: String, _ s2: String) -> Int {
        let m = s1.count
        let n = s2.count
        
        if m == 0 { return n }
        if n == 0 { return m }
        
        let s1Array = Array(s1)
        let s2Array = Array(s2)
        
        var matrix = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: m + 1)
        
        for i in 0...m { matrix[i][0] = i }
        for j in 0...n { matrix[0][j] = j }
        
        for i in 1...m {
            for j in 1...n {
                let cost = s1Array[i - 1] == s2Array[j - 1] ? 0 : 1
                matrix[i][j] = min(
                    matrix[i - 1][j] + 1,      // deletion
                    matrix[i][j - 1] + 1,       // insertion
                    matrix[i - 1][j - 1] + cost // substitution
                )
            }
        }
        
        return matrix[m][n]
    }
    
    /// Estimate remaining time based on progress
    private func estimateTimeRemaining(completed: Int, total: Int, startTime: Date) -> TimeInterval? {
        guard completed > 0, completed < total else { return nil }
        let elapsed = Date().timeIntervalSince(startTime)
        let perChunk = elapsed / Double(completed)
        return perChunk * Double(total - completed)
    }
}
