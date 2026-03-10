import Foundation
import AVFoundation

// MARK: - AudioMixer
// Combines audio buffers from system audio and microphone into a single mixed stream.
// Also tags each buffer with its source for speaker diarization.
//
// Key design decisions:
// - Uses a serial processing queue to prevent race conditions
// - Mixes by sample-level averaging (not clipping) to prevent distortion
// - Tags each segment with source (system/microphone/mixed) for basic diarization
// - Ring buffer prevents frame drops when processing queue is temporarily backed up
// - Outputs to both transcription engine and optional file writer

/// Audio source identification for basic diarization
enum AudioSource: String, Codable, Sendable {
    case system = "Remote"      // System audio = remote participants
    case microphone = "You"     // Microphone = local user
    case mixed = "Mixed"        // Mixed audio for file recording
}

/// A tagged audio buffer with source information
struct TaggedAudioBuffer: Sendable {
    let buffer: AVAudioPCMBuffer
    let time: AVAudioTime
    let source: AudioSource
}

/// Delegate protocol for receiving mixed audio output
protocol AudioMixerDelegate: AnyObject, Sendable {
    /// Called when a mixed or tagged buffer is ready for processing
    func audioMixer(_ mixer: AudioMixer, didProduceBuffer taggedBuffer: TaggedAudioBuffer)
}

/// Mixes system audio and microphone audio into a unified stream
final class AudioMixer: @unchecked Sendable {
    
    // MARK: - Properties
    
    weak var delegate: AudioMixerDelegate?
    
    /// The target audio format (must match both sources' output format)
    private let format: AVAudioFormat
    
    /// Serial queue for all mixing operations — prevents race conditions
    private let mixingQueue = DispatchQueue(label: "com.yourname.meetingmind.audiomixer", qos: .userInteractive)
    
    /// Ring buffer for system audio (prevents frame drops)
    private var systemRingBuffer: RingBuffer
    
    /// Ring buffer for microphone audio (prevents frame drops)
    private var microphoneRingBuffer: RingBuffer
    
    /// Mix interval timer
    private var mixTimer: DispatchSourceTimer?
    
    /// Whether the mixer is active
    private(set) var isActive = false
    
    /// Mix interval in seconds (how often we produce a mixed buffer)
    private let mixIntervalSeconds: Double = 0.1 // 100ms — responsive enough for live transcript
    
    // MARK: - Initialization
    
    init() {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: BuildConfiguration.Audio.targetSampleRate,
            channels: AVAudioChannelCount(BuildConfiguration.Audio.targetChannels),
            interleaved: false
        ) else {
            fatalError("Failed to create target audio format")
        }
        self.format = format
        
        let ringCapacity = Int(BuildConfiguration.Audio.targetSampleRate * BuildConfiguration.Audio.ringBufferCapacitySeconds)
        self.systemRingBuffer = RingBuffer(capacity: ringCapacity)
        self.microphoneRingBuffer = RingBuffer(capacity: ringCapacity)
    }
    
    // MARK: - Public Interface
    
    /// Start the mixer — begins periodic mixing and output
    func start() {
        guard !isActive else { return }
        
        isActive = true
        systemRingBuffer.reset()
        microphoneRingBuffer.reset()
        
        // Set up a periodic timer to mix and output buffers
        let timer = DispatchSource.makeTimerSource(queue: mixingQueue)
        timer.schedule(deadline: .now(), repeating: mixIntervalSeconds)
        timer.setEventHandler { [weak self] in
            self?.performMix()
        }
        timer.resume()
        self.mixTimer = timer
        
        Log.audio.info("Audio mixer started with \(self.mixIntervalSeconds)s mix interval")
    }
    
    /// Stop the mixer
    func stop() {
        guard isActive else { return }
        
        mixTimer?.cancel()
        mixTimer = nil
        isActive = false
        
        // Flush remaining audio
        mixingQueue.sync {
            performMix()
        }
        
        Log.audio.info("Audio mixer stopped")
    }
    
    /// Feed a system audio buffer into the mixer
    func feedSystemAudio(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard isActive else { return }
        
        mixingQueue.async { [weak self] in
            guard let self = self else { return }
            self.systemRingBuffer.write(from: buffer)
            
            // Also emit the raw system audio buffer for diarization
            let taggedBuffer = TaggedAudioBuffer(buffer: buffer, time: time, source: .system)
            self.delegate?.audioMixer(self, didProduceBuffer: taggedBuffer)
        }
    }
    
    /// Feed a microphone audio buffer into the mixer
    func feedMicrophoneAudio(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard isActive else { return }
        
        mixingQueue.async { [weak self] in
            guard let self = self else { return }
            self.microphoneRingBuffer.write(from: buffer)
            
            // Also emit the raw microphone buffer for diarization
            let taggedBuffer = TaggedAudioBuffer(buffer: buffer, time: time, source: .microphone)
            self.delegate?.audioMixer(self, didProduceBuffer: taggedBuffer)
        }
    }
    
    // MARK: - Mixing
    
    /// Perform the actual mix of available audio from both ring buffers
    /// Called on mixingQueue
    private func performMix() {
        let framesToMix = AVAudioFrameCount(format.sampleRate * mixIntervalSeconds)
        
        let systemAvailable = systemRingBuffer.availableFrames
        let micAvailable = microphoneRingBuffer.availableFrames
        
        // Only mix if we have data from at least one source
        guard systemAvailable > 0 || micAvailable > 0 else { return }
        
        let frameCount = max(
            min(AVAudioFrameCount(systemAvailable), framesToMix),
            min(AVAudioFrameCount(micAvailable), framesToMix)
        )
        
        guard frameCount > 0 else { return }
        
        guard let mixedBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            Log.audio.error("Failed to create mixed buffer")
            return
        }
        mixedBuffer.frameLength = frameCount
        
        guard let outputData = mixedBuffer.floatChannelData?[0] else { return }
        
        // Initialize to zero
        memset(outputData, 0, Int(frameCount) * MemoryLayout<Float>.size)
        
        // Read and mix system audio
        let hasSys = systemAvailable > 0
        let hasMic = micAvailable > 0
        
        if hasSys {
            let tempBuffer = UnsafeMutablePointer<Float>.allocate(capacity: Int(frameCount))
            defer { tempBuffer.deallocate() }
            memset(tempBuffer, 0, Int(frameCount) * MemoryLayout<Float>.size)
            
            let sysRead = systemRingBuffer.read(into: tempBuffer, frameCount: Int(frameCount))
            if sysRead > 0 {
                for i in 0..<sysRead {
                    outputData[i] += tempBuffer[i]
                }
            }
        }
        
        if hasMic {
            let tempBuffer = UnsafeMutablePointer<Float>.allocate(capacity: Int(frameCount))
            defer { tempBuffer.deallocate() }
            memset(tempBuffer, 0, Int(frameCount) * MemoryLayout<Float>.size)
            
            let micRead = microphoneRingBuffer.read(into: tempBuffer, frameCount: Int(frameCount))
            if micRead > 0 {
                for i in 0..<micRead {
                    outputData[i] += tempBuffer[i]
                }
            }
        }
        
        // If both sources contributed, average to prevent clipping
        if hasSys && hasMic {
            for i in 0..<Int(frameCount) {
                outputData[i] *= 0.5
            }
        }
        
        // Emit the mixed buffer
        let time = AVAudioTime(sampleTime: 0, atRate: format.sampleRate)
        let taggedBuffer = TaggedAudioBuffer(buffer: mixedBuffer, time: time, source: .mixed)
        delegate?.audioMixer(self, didProduceBuffer: taggedBuffer)
    }
}

// MARK: - Ring Buffer
// Lock-free-ish ring buffer for Float32 audio samples.
// Designed to be written and read from the same serial queue (mixingQueue).

struct RingBuffer {
    private var storage: [Float]
    private var writePosition: Int = 0
    private var readPosition: Int = 0
    private let capacity: Int
    private var count: Int = 0
    
    var availableFrames: Int { count }
    
    init(capacity: Int) {
        self.capacity = capacity
        self.storage = [Float](repeating: 0, count: capacity)
    }
    
    mutating func reset() {
        writePosition = 0
        readPosition = 0
        count = 0
    }
    
    /// Write samples from an AVAudioPCMBuffer (mono channel 0 only)
    mutating func write(from buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let framesToWrite = Int(buffer.frameLength)
        
        for i in 0..<framesToWrite {
            storage[writePosition] = channelData[i]
            writePosition = (writePosition + 1) % capacity
        }
        
        count = min(count + framesToWrite, capacity)
        
        // If we overwrote unread data, advance read position
        if count == capacity {
            readPosition = writePosition
        }
    }
    
    /// Read up to frameCount samples into the destination pointer
    /// Returns the number of frames actually read
    mutating func read(into destination: UnsafeMutablePointer<Float>, frameCount: Int) -> Int {
        let framesToRead = min(frameCount, count)
        guard framesToRead > 0 else { return 0 }
        
        for i in 0..<framesToRead {
            destination[i] = storage[readPosition]
            readPosition = (readPosition + 1) % capacity
        }
        
        count -= framesToRead
        return framesToRead
    }
}
