import XCTest
@testable import MeetingMindCore

final class BuildConfigurationTests: XCTestCase {
    
    // MARK: - Audio Configuration
    
    func testAudioSampleRate() {
        XCTAssertEqual(BuildConfiguration.Audio.targetSampleRate, 16000.0)
    }
    
    func testAudioBufferSize() {
        XCTAssertEqual(BuildConfiguration.Audio.tapBufferSize, 4096)
    }
    
    func testAudioChannelCount() {
        XCTAssertEqual(BuildConfiguration.Audio.channelCount, 1)
    }
    
    // MARK: - Whisper Configuration
    
    func testWhisperChunkDuration() {
        XCTAssertEqual(BuildConfiguration.Whisper.chunkDurationSeconds, 30)
    }
    
    func testWhisperOverlapDuration() {
        XCTAssertEqual(BuildConfiguration.Whisper.chunkOverlapSeconds, 5)
    }
    
    func testWhisperChunkHasOverlap() {
        XCTAssertGreaterThan(
            BuildConfiguration.Whisper.chunkDurationSeconds,
            BuildConfiguration.Whisper.chunkOverlapSeconds,
            "Chunk duration must be greater than overlap"
        )
    }
    
    // MARK: - Claude Configuration
    
    func testClaudeModels() {
        XCTAssertFalse(BuildConfiguration.Claude.sonnetModel.isEmpty)
        XCTAssertFalse(BuildConfiguration.Claude.haikuModel.isEmpty)
    }
    
    func testClaudeMaxTokens() {
        XCTAssertGreaterThan(BuildConfiguration.Claude.maxTokens, 0)
    }
    
    func testClaudeWordLimit() {
        XCTAssertGreaterThan(BuildConfiguration.Claude.maxTranscriptWordsPerChunk, 0)
    }
    
    // MARK: - Trial Configuration
    
    func testTrialLimit() {
        XCTAssertEqual(BuildConfiguration.Trial.freeMeetingLimit, 5)
    }
    
    // MARK: - Product IDs
    
    func testProductIDs() {
        XCTAssertFalse(BuildConfiguration.ProductID.proMonthly.isEmpty)
        XCTAssertFalse(BuildConfiguration.ProductID.proYearly.isEmpty)
        XCTAssertFalse(BuildConfiguration.ProductID.proLifetime.isEmpty)
    }
    
    // MARK: - File Paths
    
    func testFilePathsExist() {
        let appSupport = BuildConfiguration.FilePath.appSupportDirectory
        XCTAssertFalse(appSupport.path.isEmpty)
        
        let audioDir = BuildConfiguration.FilePath.audioDirectory
        XCTAssertFalse(audioDir.path.isEmpty)
    }
}
