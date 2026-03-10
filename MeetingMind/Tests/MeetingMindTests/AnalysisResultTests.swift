import XCTest
@testable import MeetingMindCore

final class AnalysisResultTests: XCTestCase {
    
    // MARK: - JSON Parsing
    
    func testAnalysisResultDecoding() throws {
        let json = """
        {
            "summary": "The team discussed Q4 roadmap priorities.",
            "decisions": ["Ship feature X by October", "Hire 2 more engineers"],
            "action_items": [
                {
                    "task": "Review the budget proposal",
                    "owner": "Alice",
                    "deadline": "Friday"
                },
                {
                    "task": "Schedule follow-up meeting",
                    "owner": null,
                    "deadline": null
                }
            ],
            "topics": ["Roadmap", "Hiring", "Budget"],
            "sentiment": "Productive and focused"
        }
        """
        
        let data = json.data(using: .utf8)!
        let result = try JSONDecoder().decode(AnalysisResult.self, from: data)
        
        XCTAssertEqual(result.summary, "The team discussed Q4 roadmap priorities.")
        XCTAssertEqual(result.decisions.count, 2)
        XCTAssertEqual(result.actionItems.count, 2)
        XCTAssertEqual(result.actionItems[0].task, "Review the budget proposal")
        XCTAssertEqual(result.actionItems[0].owner, "Alice")
        XCTAssertEqual(result.actionItems[0].deadline, "Friday")
        XCTAssertNil(result.actionItems[1].owner)
        XCTAssertEqual(result.topics.count, 3)
        XCTAssertEqual(result.sentiment, "Productive and focused")
    }
    
    func testAnalysisResultWithEmptyFields() throws {
        let json = """
        {
            "summary": "Short meeting.",
            "decisions": [],
            "action_items": [],
            "topics": [],
            "sentiment": "Neutral"
        }
        """
        
        let data = json.data(using: .utf8)!
        let result = try JSONDecoder().decode(AnalysisResult.self, from: data)
        
        XCTAssertEqual(result.summary, "Short meeting.")
        XCTAssertTrue(result.decisions.isEmpty)
        XCTAssertTrue(result.actionItems.isEmpty)
        XCTAssertTrue(result.topics.isEmpty)
    }
    
    // MARK: - Analysis Progress
    
    func testAnalysisStageDescriptions() {
        XCTAssertFalse(AnalysisStage.preparing.description.isEmpty)
        XCTAssertFalse(AnalysisStage.transcribing.description.isEmpty)
        XCTAssertFalse(AnalysisStage.analyzing.description.isEmpty)
        XCTAssertFalse(AnalysisStage.saving.description.isEmpty)
        XCTAssertFalse(AnalysisStage.complete.description.isEmpty)
        XCTAssertFalse(AnalysisStage.failed.description.isEmpty)
    }
    
    func testAnalysisProgressPercentage() {
        let progress = AnalysisProgress(stage: .analyzing, detail: "Chunk 2 of 3")
        XCTAssertGreaterThan(progress.percentage, 0)
        XCTAssertLessThanOrEqual(progress.percentage, 1.0)
    }
    
    // MARK: - QA Message
    
    func testQAMessageCreation() {
        let msg = QAMessage(role: .user, content: "What decisions were made?")
        
        XCTAssertEqual(msg.role, .user)
        XCTAssertEqual(msg.content, "What decisions were made?")
    }
    
    func testQARoleValues() {
        XCTAssertEqual(QARole.user.rawValue, "user")
        XCTAssertEqual(QARole.assistant.rawValue, "assistant")
    }
}
