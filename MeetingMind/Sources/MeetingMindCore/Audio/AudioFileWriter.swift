import Foundation
import AVFoundation

// MARK: - AudioFileWriter
// Writes mixed PCM audio to an M4A file using AVAssetWriter.
// Handles the async completion lifecycle required by AVAssetWriter.
//
// Key design decisions:
// - Writes to Application Support/MeetingMind/Recordings/
// - Uses AAC encoding for efficient storage (1 hour ≈ 30MB)
// - Handles graceful finalization on recording stop
// - Can recover partial files if app crashes (AVAssetWriter marks file as incomplete but readable)
// - Serial queue for all write operations to prevent concurrent access

/// Errors specific to audio file writing
enum AudioFileWriterError: LocalizedError {
    case writerCreationFailed(underlying: Error)
    case inputCreationFailed
    case writingFailed(underlying: Error)
    case finalizationFailed(underlying: Error)
    case notRecording
    
    var errorDescription: String? {
        switch self {
        case .writerCreationFailed(let error):
            return "Failed to create audio file writer: \(error.localizedDescription)"
        case .inputCreationFailed:
            return "Failed to create audio input for file writer."
        case .writingFailed(let error):
            return "Audio file writing error: \(error.localizedDescription)"
        case .finalizationFailed(let error):
            return "Failed to finalize audio file: \(error.localizedDescription)"
        case .notRecording:
            return "Cannot write audio — not currently recording."
        }
    }
}

/// Writes audio to an M4A file
actor AudioFileWriter {
    
    // MARK: - Properties
    
    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private(set) var outputURL: URL?
    private(set) var isWriting = false
    
    /// Total frames written (for progress tracking)
    private var framesWritten: Int64 = 0
    
    /// Whether we've started the writer session (deferred until first buffer)
    private var sessionStarted = false
    
    // MARK: - Public Interface
    
    /// Start writing to a new file
    /// Returns the URL of the file being written
    func startWriting(meetingID: UUID) throws -> URL {
        guard !isWriting else {
            Log.audio.warning("Audio file writer already active")
            if let url = outputURL { return url }
            throw AudioFileWriterError.notRecording
        }
        
        // Ensure recordings directory exists
        try BuildConfiguration.Paths.ensureDirectoriesExist()
        
        // Generate filename
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let dateString = dateFormatter.string(from: Date())
        let filename = "meeting-\(meetingID.uuidString.prefix(8))-\(dateString).m4a"
        let fileURL = BuildConfiguration.Paths.recordingsDirectory.appendingPathComponent(filename)
        
        // Create AVAssetWriter
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: fileURL, fileType: .m4a)
        } catch {
            throw AudioFileWriterError.writerCreationFailed(underlying: error)
        }
        
        // Configure audio input with AAC encoding
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: BuildConfiguration.Audio.targetSampleRate,
            AVNumberOfChannelsKey: BuildConfiguration.Audio.targetChannels,
            AVEncoderBitRateKey: 128_000, // 128kbps — good quality for speech
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        input.expectsMediaDataInRealTime = true
        
        guard writer.canAdd(input) else {
            throw AudioFileWriterError.inputCreationFailed
        }
        
        writer.add(input)
        
        guard writer.startWriting() else {
            let error = writer.error ?? NSError(domain: "AudioFileWriter", code: -1)
            throw AudioFileWriterError.writerCreationFailed(underlying: error)
        }
        
        self.assetWriter = writer
        self.audioInput = input
        self.outputURL = fileURL
        self.isWriting = true
        self.sessionStarted = false
        self.framesWritten = 0
        
        Log.audio.info("Audio file writer started: \(filename)")
        
        return fileURL
    }
    
    /// Write a buffer to the file
    func writeBuffer(_ buffer: AVAudioPCMBuffer) {
        guard isWriting, let input = audioInput, let writer = assetWriter else { return }
        
        guard writer.status == .writing else {
            if let error = writer.error {
                Log.audio.error("Asset writer in error state: \(error.localizedDescription)")
            }
            return
        }
        
        // Convert AVAudioPCMBuffer to CMSampleBuffer for AVAssetWriter
        guard let sampleBuffer = buffer.toCMSampleBuffer(framesWritten: framesWritten) else {
            Log.audio.warning("Failed to convert PCM buffer to CMSampleBuffer for file writing")
            return
        }
        
        // Start session on first buffer
        if !sessionStarted {
            let startTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            writer.startSession(atSourceTime: startTime)
            sessionStarted = true
        }
        
        // Write if ready
        if input.isReadyForMoreMediaData {
            input.append(sampleBuffer)
            framesWritten += Int64(buffer.frameLength)
        } else {
            Log.audio.warning("Audio input not ready — potential frame drop in recording file (transcript unaffected)")
        }
    }
    
    /// Finalize the file and return the URL
    func stopWriting() async throws -> URL? {
        guard isWriting, let writer = assetWriter, let input = audioInput else {
            return outputURL
        }
        
        input.markAsFinished()
        
        return try await withCheckedThrowingContinuation { continuation in
            writer.finishWriting {
                if writer.status == .completed {
                    Log.audio.info("Audio file finalized: \(self.framesWritten) frames written")
                    continuation.resume(returning: self.outputURL)
                } else if let error = writer.error {
                    Log.audio.error("Audio file finalization failed: \(error.localizedDescription)")
                    continuation.resume(throwing: AudioFileWriterError.finalizationFailed(underlying: error))
                } else {
                    continuation.resume(returning: self.outputURL)
                }
            }
        }
    }
    
    /// Total duration written so far (in seconds)
    var durationWritten: TimeInterval {
        Double(framesWritten) / BuildConfiguration.Audio.targetSampleRate
    }
    
    /// Delete the current recording file (for cleanup on cancellation)
    func deleteCurrentFile() {
        guard let url = outputURL else { return }
        
        isWriting = false
        assetWriter = nil
        audioInput = nil
        
        do {
            try FileManager.default.removeItem(at: url)
            Log.audio.info("Deleted recording file: \(url.lastPathComponent)")
        } catch {
            Log.audio.warning("Failed to delete recording file: \(error.localizedDescription)")
        }
        
        outputURL = nil
    }
}

// MARK: - AVAudioPCMBuffer → CMSampleBuffer Conversion

extension AVAudioPCMBuffer {
    /// Convert this PCM buffer to a CMSampleBuffer for AVAssetWriter
    func toCMSampleBuffer(framesWritten: Int64) -> CMSampleBuffer? {
        let frameCount = Int(frameLength)
        guard frameCount > 0, let channelData = floatChannelData else { return nil }
        
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let totalBytes = frameCount * bytesPerFrame
        
        // Create format description
        var formatDescription: CMAudioFormatDescription?
        var asbd = format.streamDescription.pointee
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        
        guard status == noErr, let fmtDesc = formatDescription else { return nil }
        
        // Create block buffer with audio data
        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: totalBytes,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: totalBytes,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        
        guard blockStatus == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }
        
        // Copy audio data into block buffer
        let copyStatus = CMBlockBufferReplaceDataBytes(
            with: channelData[0],
            blockBuffer: block,
            offsetIntoDestination: 0,
            dataLength: totalBytes
        )
        
        guard copyStatus == kCMBlockBufferNoErr else { return nil }
        
        // Create sample buffer
        var sampleBuffer: CMSampleBuffer?
        let sampleRate = format.sampleRate
        let presentationTime = CMTime(value: framesWritten, timescale: CMTimeScale(sampleRate))
        let duration = CMTime(value: Int64(frameCount), timescale: CMTimeScale(sampleRate))
        
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        
        var sampleSize = totalBytes
        
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: fmtDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        
        guard sampleStatus == noErr else { return nil }
        
        return sampleBuffer
    }
}
