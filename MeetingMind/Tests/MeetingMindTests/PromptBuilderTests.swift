import XCTest
@testable import MeetingMindCore

final class PromptBuilderTests: XCTestCase {
    
    // MARK: - Analysis System Prompt
    
    func testAnalysisSystemPromptContainsCriticalElements() {
        let prompt = PromptBuilder.analysisSystemPrompt()
        
        XCTAssertTrue(prompt.contains("JSON"))
        XCTAssertTrue(prompt.contains("summary"))
        XCTAssertTrue(prompt.contains("action_items"))
        XCTAssertTrue(prompt.contains("decisions"))
        XCTAssertTrue(prompt.contains("topics"))
        XCTAssertTrue(prompt.contains("sentiment"))
    }
    
    // MARK: - Analysis User Prompt
    
    func testAnalysisUserPromptIncludesTranscript() {
        let transcript = "Alice: Let's discuss the roadmap. Bob: I agree."
        let metadata = MeetingMetadata(title: nil, dateString: "Jan 1, 2024", durationString: "30m", attendees: nil)
        let prompt = PromptBuilder.analysisUserPrompt(transcript: transcript, metadata: metadata)
        
        XCTAssertTrue(prompt.contains(transcript))
    }
    
    func testAnalysisUserPromptIncludesMeetingTitle() {
        let metadata = MeetingMetadata(title: "Q4 Planning", dateString: "Jan 1, 2024", durationString: "30m", attendees: nil)
        let prompt = PromptBuilder.analysisUserPrompt(
            transcript: "Test content",
            metadata: metadata
        )
        
        XCTAssertTrue(prompt.contains("Q4 Planning"))
    }
    
    // MARK: - Chunk Analysis
    
    func testChunkAnalysisPromptIncludesChunkInfo() {
        let prompt = PromptBuilder.chunkAnalysisPrompt(
            chunkIndex: 2,
            totalChunks: 5,
            transcript: "Some transcript text here"
        )
        
        XCTAssertTrue(prompt.contains("3")) // chunkIndex 2 -> displayed as part 3 (1-indexed)
        XCTAssertTrue(prompt.contains("5"))
        XCTAssertTrue(prompt.contains("Some transcript text here"))
    }
    
    // MARK: - Synthesis Prompt
    
    func testSynthesisPromptCombinesAnalyses() {
        let analyses = [
            "Part 1: Discussed roadmap",
            "Part 2: Action items assigned"
        ]
        let metadata = MeetingMetadata(title: nil, dateString: "Jan 1, 2024", durationString: "1h", attendees: nil)
        let prompt = PromptBuilder.synthesisPrompt(chunkSummaries: analyses, metadata: metadata)
        
        XCTAssertTrue(prompt.contains("Part 1"))
        XCTAssertTrue(prompt.contains("Part 2"))
    }
    
    // MARK: - Q&A Prompts
    
    func testQASystemPromptExists() {
        let prompt = PromptBuilder.qaSystemPrompt()
        XCTAssertFalse(prompt.isEmpty)
    }
    
    func testQAUserPromptIncludesQuestion() {
        let prompt = PromptBuilder.qaUserPrompt(
            transcript: "Full transcript here",
            conversationHistory: [],
            question: "What were the key decisions?"
        )
        
        XCTAssertTrue(prompt.contains("What were the key decisions?"))
        XCTAssertTrue(prompt.contains("Full transcript here"))
    }
    
    // MARK: - Model Routing
    
    func testRouteQAModelSimpleQuestion() {
        let model = PromptBuilder.routeQAModel(for: "What time did the meeting start?")
        // Simple factual questions should route to Haiku
        XCTAssertEqual(model, BuildConfiguration.Claude.haikuModel)
    }
    
    func testRouteQAModelComplexQuestion() {
        let model = PromptBuilder.routeQAModel(for: "Can you analyze the strategic implications and summarize the key themes?")
        // Complex analytical questions should route to Sonnet
        XCTAssertEqual(model, BuildConfiguration.Claude.sonnetModel)
    }
}
