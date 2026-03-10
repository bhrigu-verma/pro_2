import XCTest
@testable import MeetingMindCore

final class DatabaseTests: XCTestCase {
    
    // MARK: - Meeting CRUD
    
    func testMeetingCreation() {
        let meeting = Meeting()
        
        XCTAssertFalse(meeting.id.uuidString.isEmpty)
        XCTAssertEqual(meeting.status, .recording)
        XCTAssertEqual(meeting.title, "Untitled Meeting")
        XCTAssertNil(meeting.endDate)
        XCTAssertNil(meeting.summary)
        XCTAssertEqual(meeting.wordCount, 0)
    }
    
    func testMeetingFormattedDuration() {
        var meeting = Meeting()
        meeting.startDate = Date()
        meeting.endDate = meeting.startDate.addingTimeInterval(3661) // 1h 1m 1s
        
        let duration = meeting.formattedDuration
        XCTAssertTrue(duration.contains("1h") || duration.contains("01:01"))
    }
    
    func testMeetingTopicsEncoding() {
        var meeting = Meeting()
        meeting.topics = ["Swift", "Architecture", "Testing"]
        
        XCTAssertEqual(meeting.topics.count, 3)
        XCTAssertTrue(meeting.topics.contains("Swift"))
    }
    
    func testMeetingDecisionsEncoding() {
        var meeting = Meeting()
        meeting.decisions = ["Use SwiftUI", "Ship by Q4"]
        
        XCTAssertEqual(meeting.decisions.count, 2)
    }
    
    // MARK: - TranscriptSegment
    
    func testTranscriptSegmentCreation() {
        let meetingID = UUID()
        let entry = TranscriptEntry(
            id: UUID(),
            text: "Hello world",
            startTime: 5.0,
            endTime: 7.5,
            speaker: "Speaker 1",
            isFinal: true,
            engine: .appleSpeech,
            confidence: 0.95
        )
        
        let segment = TranscriptSegment(meetingID: meetingID, entry: entry, sequenceIndex: 0)
        
        XCTAssertEqual(segment.meetingID, meetingID)
        XCTAssertEqual(segment.text, "Hello world")
        XCTAssertEqual(segment.startTime, 5.0)
        XCTAssertEqual(segment.endTime, 7.5)
        XCTAssertEqual(segment.speaker, "Speaker 1")
        XCTAssertTrue(segment.isFinal)
        XCTAssertEqual(segment.confidence, 0.95)
    }
    
    func testTranscriptSegmentTimestampFormatting() {
        let segment = TranscriptSegment(
            meetingID: UUID(),
            entry: TranscriptEntry(
                id: UUID(),
                text: "Test",
                startTime: 3661, // 1:01:01
                endTime: 3665,
                speaker: "Test",
                isFinal: true,
                engine: .appleSpeech,
                confidence: 1.0
            ),
            sequenceIndex: 0
        )
        
        let formatted = segment.formattedTimestamp
        XCTAssertFalse(formatted.isEmpty)
    }
    
    // MARK: - ActionItem
    
    func testActionItemCreation() {
        let meetingID = UUID()
        let item = ActionItem(
            meetingID: meetingID,
            task: "Review PR #42",
            owner: "Alice",
            deadline: "Friday",
            sortOrder: 0
        )
        
        XCTAssertEqual(item.meetingID, meetingID)
        XCTAssertEqual(item.task, "Review PR #42")
        XCTAssertEqual(item.owner, "Alice")
        XCTAssertEqual(item.deadline, "Friday")
        XCTAssertFalse(item.isCompleted)
        XCTAssertNil(item.reminderID)
    }
    
    func testActionItemToggle() {
        var item = ActionItem(
            meetingID: UUID(),
            task: "Test task",
            owner: nil,
            deadline: nil,
            sortOrder: 0
        )
        
        XCTAssertFalse(item.isCompleted)
        item.isCompleted = true
        XCTAssertTrue(item.isCompleted)
    }
}
