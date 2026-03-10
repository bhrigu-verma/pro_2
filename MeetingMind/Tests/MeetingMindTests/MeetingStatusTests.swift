import XCTest
@testable import MeetingMindCore

final class MeetingStatusTests: XCTestCase {
    
    // MARK: - Valid Transitions
    
    func testRecordingToProcessing() {
        XCTAssertTrue(MeetingStatus.recording.canTransition(to: .processing))
    }
    
    func testRecordingToFailed() {
        XCTAssertTrue(MeetingStatus.recording.canTransition(to: .failed))
    }
    
    func testProcessingToTranscribed() {
        XCTAssertTrue(MeetingStatus.processing.canTransition(to: .transcribed))
    }
    
    func testProcessingToFailed() {
        XCTAssertTrue(MeetingStatus.processing.canTransition(to: .failed))
    }
    
    func testTranscribedToAnalyzed() {
        XCTAssertTrue(MeetingStatus.transcribed.canTransition(to: .analyzed))
    }
    
    func testTranscribedToFailed() {
        XCTAssertTrue(MeetingStatus.transcribed.canTransition(to: .failed))
    }
    
    // MARK: - Invalid Transitions
    
    func testCannotGoBackwards() {
        XCTAssertFalse(MeetingStatus.analyzed.canTransition(to: .recording))
        XCTAssertFalse(MeetingStatus.transcribed.canTransition(to: .recording))
        XCTAssertFalse(MeetingStatus.processing.canTransition(to: .recording))
    }
    
    func testCannotSkipSteps() {
        XCTAssertFalse(MeetingStatus.recording.canTransition(to: .analyzed))
        XCTAssertFalse(MeetingStatus.recording.canTransition(to: .transcribed))
    }
    
    // MARK: - Symbol Names
    
    func testAllStatusesHaveSymbols() {
        for status in [MeetingStatus.recording, .processing, .transcribed, .analyzed, .failed] {
            XCTAssertFalse(status.symbolName.isEmpty, "\(status) should have a symbol name")
        }
    }
}
