import Foundation
import AVFoundation
import ScreenCaptureKit

// MARK: - SystemAudioCapture
// Captures system audio (remote meeting participants) via ScreenCaptureKit.
// Delivers audio buffers resampled to 16kHz mono Float32 for transcription.
//
// Key design decisions:
// - Audio-only capture (no video) to minimize resource usage
// - excludesCurrentProcessAudio = true to prevent feedback loops
// - Resampling happens on the ScreenCaptureKit delivery queue, not a separate queue
// - All errors are surfaced via the delegate, never silently swallowed

/// Errors specific to system audio capture
enum SystemAudioCaptureError: LocalizedError {
    case screenRecordingPermissionDenied
    case noDisplayFound
    case streamConfigurationFailed(underlying: Error)
    case streamStartFailed(underlying: Error)
    case audioConversionFailed
    case invalidSampleBuffer
    
    var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionDenied:
            return "Screen Recording permission is required to capture system audio. Please grant access in System Settings → Privacy & Security → Screen Recording."
        case .noDisplayFound:
            return "No display found for audio capture."
        case .streamConfigurationFailed(let error):
            return "Failed to configure audio capture stream: \(error.localizedDescription)"
        case .streamStartFailed(let error):
            return "Failed to start audio capture stream: \(error.localizedDescription)"
        case .audioConversionFailed:
            return "Failed to convert system audio to the required format."
        case .invalidSampleBuffer:
            return "Received invalid audio data from system audio capture."
        }
    }
}

/// Delegate protocol for receiving system audio buffers and errors
protocol SystemAudioCaptureDelegate: AnyObject, Sendable {
    func systemAudioCapture(_ capture: SystemAudioCapture, didOutputBuffer buffer: AVAudioPCMBuffer, at time: AVAudioTime)
    func systemAudioCapture(_ capture: SystemAudioCapture, didEncounterError error: SystemAudioCaptureError)
    func systemAudioCaptureDidStop(_ capture: SystemAudioCapture)
}

/// Captures system-wide audio using ScreenCaptureKit
final class SystemAudioCapture: NSObject, @unchecked Sendable {
    
    // MARK: - Properties
    
    weak var delegate: SystemAudioCaptureDelegate?
    
    private var stream: SCStream?
    private let processingQueue = DispatchQueue(label: "com.yourname.meetingmind.systemaudio", qos: .userInteractive)
    
    /// Target audio format: 16kHz mono Float32 (Whisper native)
    private let targetFormat: AVAudioFormat
    
    /// Converter for resampling from system format to target format
    private var audioConverter: AVAudioConverter?
    
    /// Whether capture is currently active
    private(set) var isCapturing = false
    
    // MARK: - Initialization
    
    override init() {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: BuildConfiguration.Audio.targetSampleRate,
            channels: AVAudioChannelCount(BuildConfiguration.Audio.targetChannels),
            interleaved: false
        ) else {
            fatalError("Failed to create target audio format — this indicates a programming error")
        }
        self.targetFormat = format
        super.init()
    }
    
    // MARK: - Public Interface
    
    /// Start capturing system audio
    func startCapture() async throws {
        guard !isCapturing else {
            Log.audio.warning("System audio capture already active, ignoring start request")
            return
        }
        
        // Get shareable content (displays) — this implicitly checks Screen Recording permission
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            Log.audio.error("Screen Recording permission likely denied: \(error.localizedDescription)")
            throw SystemAudioCaptureError.screenRecordingPermissionDenied
        }
        
        guard let display = content.displays.first else {
            Log.audio.error("No display found for system audio capture")
            throw SystemAudioCaptureError.noDisplayFound
        }
        
        // Configure for audio-only capture
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.channelCount = 2 // Stereo from system, we'll convert to mono
        configuration.sampleRate = 48000 // Standard system audio rate
        
        // Minimize video overhead — we only want audio
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1) // 1 fps minimum
        configuration.showsCursor = false
        
        // Create a content filter for the display
        let filter = SCContentFilter(display: display, excludingWindows: [])
        
        // Create and configure the stream
        let scStream = SCStream(filter: filter, configuration: configuration, delegate: self)
        
        do {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: processingQueue)
        } catch {
            Log.audio.error("Failed to add audio stream output: \(error.localizedDescription)")
            throw SystemAudioCaptureError.streamConfigurationFailed(underlying: error)
        }
        
        // Start the stream
        do {
            try await scStream.startCapture()
        } catch {
            Log.audio.error("Failed to start system audio capture: \(error.localizedDescription)")
            throw SystemAudioCaptureError.streamStartFailed(underlying: error)
        }
        
        self.stream = scStream
        self.isCapturing = true
        Log.audio.info("System audio capture started successfully")
    }
    
    /// Stop capturing system audio
    func stopCapture() async {
        guard let stream = stream, isCapturing else {
            Log.audio.warning("System audio capture not active, ignoring stop request")
            return
        }
        
        do {
            try await stream.stopCapture()
            Log.audio.info("System audio capture stopped successfully")
        } catch {
            Log.audio.warning("Error stopping system audio capture (non-fatal): \(error.localizedDescription)")
        }
        
        self.stream = nil
        self.audioConverter = nil
        self.isCapturing = false
    }
    
    // MARK: - Audio Conversion
    
    /// Convert a CMSampleBuffer from ScreenCaptureKit to an AVAudioPCMBuffer in target format
    private func convertToTargetFormat(_ sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDescription = sampleBuffer.formatDescription else {
            Log.audio.error("CMSampleBuffer has no format description")
            return nil
        }
        
        let audioStreamBasicDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)
        guard let asbd = audioStreamBasicDescription?.pointee else {
            Log.audio.error("Failed to get AudioStreamBasicDescription from sample buffer")
            return nil
        }
        
        var mutableASBD = asbd
        guard let sourceFormat = AVAudioFormat(streamDescription: &mutableASBD) else {
            Log.audio.error("Failed to create AVAudioFormat from source ASBD")
            return nil
        }
        
        // Create or update converter if source format changed
        if audioConverter == nil || audioConverter?.inputFormat != sourceFormat {
            audioConverter = AVAudioConverter(from: sourceFormat, to: targetFormat)
            if audioConverter == nil {
                Log.audio.error("Failed to create audio converter from \(sourceFormat) to \(self.targetFormat)")
                return nil
            }
            Log.audio.info("Created audio converter: \(asbd.mSampleRate)Hz \(asbd.mChannelsPerFrame)ch → \(self.targetFormat.sampleRate)Hz \(self.targetFormat.channelCount)ch")
        }
        
        guard let converter = audioConverter else { return nil }
        
        // Get the audio buffer list from the CMSampleBuffer
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            Log.audio.error("CMSampleBuffer has no data buffer")
            return nil
        }
        
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0 else { return nil }
        
        // Create source PCM buffer
        guard let sourcePCMBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(frameCount)) else {
            Log.audio.error("Failed to create source PCM buffer")
            return nil
        }
        sourcePCMBuffer.frameLength = AVAudioFrameCount(frameCount)
        
        // Copy data from CMBlockBuffer to AVAudioPCMBuffer
        var lengthAtOffset: Int = 0
        var totalLength: Int = 0
        var dataPointer: UnsafeMutablePointer<CChar>?
        
        let status = CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: &lengthAtOffset, totalLengthOut: &totalLength, dataPointerOut: &dataPointer)
        
        guard status == kCMBlockBufferNoErr, let srcData = dataPointer else {
            Log.audio.error("Failed to get data pointer from CMBlockBuffer: \(status)")
            return nil
        }
        
        // Copy source audio data
        if let channelData = sourcePCMBuffer.floatChannelData {
            let bytesPerFrame = Int(sourceFormat.streamDescription.pointee.mBytesPerFrame)
            let channelCount = Int(sourceFormat.channelCount)
            
            if sourceFormat.isInterleaved {
                // Interleaved: copy directly
                memcpy(channelData[0], srcData, min(totalLength, frameCount * bytesPerFrame))
            } else {
                // Non-interleaved: copy each channel
                let framesBytes = frameCount * Int(MemoryLayout<Float>.size)
                for ch in 0..<channelCount {
                    let offset = ch * framesBytes
                    if offset + framesBytes <= totalLength {
                        memcpy(channelData[ch], srcData.advanced(by: offset), framesBytes)
                    }
                }
            }
        }
        
        // Calculate output frame count based on sample rate ratio
        let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(frameCount) * ratio)
        
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCount) else {
            Log.audio.error("Failed to create output PCM buffer")
            return nil
        }
        
        // Perform conversion
        var conversionError: NSError?
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            outStatus.pointee = .haveData
            return sourcePCMBuffer
        }
        
        let conversionStatus = converter.convert(to: outputBuffer, error: &conversionError, withInputFrom: inputBlock)
        
        switch conversionStatus {
        case .haveData:
            return outputBuffer
        case .endOfStream:
            return outputBuffer.frameLength > 0 ? outputBuffer : nil
        case .error:
            if let error = conversionError {
                Log.audio.error("Audio conversion error: \(error.localizedDescription)")
            }
            return nil
        case .inputRanDry:
            return outputBuffer.frameLength > 0 ? outputBuffer : nil
        @unknown default:
            return nil
        }
    }
}

// MARK: - SCStreamOutput

extension SystemAudioCapture: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Only process audio samples
        guard type == .audio else { return }
        
        // Validate the sample buffer
        guard CMSampleBufferIsValid(sampleBuffer) else {
            Log.audio.warning("Received invalid sample buffer from ScreenCaptureKit")
            return
        }
        
        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return }
        
        // Convert to target format
        guard let pcmBuffer = convertToTargetFormat(sampleBuffer) else {
            delegate?.systemAudioCapture(self, didEncounterError: .audioConversionFailed)
            return
        }
        
        // Create a time reference
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let hostTime = AudioConvertHostTimeToNanos(
            AudioConvertNanosToHostTime(UInt64(presentationTime.seconds * 1_000_000_000))
        )
        let audioTime = AVAudioTime(hostTime: hostTime, sampleTime: 0, atRate: targetFormat.sampleRate)
        
        delegate?.systemAudioCapture(self, didOutputBuffer: pcmBuffer, at: audioTime)
    }
}

// MARK: - SCStreamDelegate

extension SystemAudioCapture: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.audio.error("System audio stream stopped with error: \(error.localizedDescription)")
        isCapturing = false
        self.stream = nil
        audioConverter = nil
        
        delegate?.systemAudioCaptureDidStop(self)
    }
}
