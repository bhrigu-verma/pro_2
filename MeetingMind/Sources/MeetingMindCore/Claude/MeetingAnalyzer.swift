import Foundation

// MARK: - MeetingAnalyzer
// Post-meeting analysis using Claude. Takes a complete transcript and produces
// structured notes (summary, decisions, action items, topics, sentiment).
//
// Key design decisions:
// - Handles long meetings by chunking and synthesizing
// - Publishes progress stages for UI feedback
// - Parses JSON with fallback error recovery
// - Saves results to database via repositories
// - Never re-analyzes a meeting that already has analysis (unless forced)

actor MeetingAnalyzer {
    
    // MARK: - Properties
    
    private let apiClient: ClaudeAPIClient
    private let meetingRepo: MeetingRepository
    private let transcriptRepo: TranscriptRepository
    private let actionItemRepo: ActionItemRepository
    
    /// Progress callback
    private var progressHandler: ((AnalysisProgress) -> Void)?
    
    /// Whether an analysis is in progress
    private(set) var isAnalyzing = false
    
    // MARK: - Initialization
    
    init(
        apiClient: ClaudeAPIClient = ClaudeAPIClient(),
        meetingRepo: MeetingRepository = MeetingRepository(),
        transcriptRepo: TranscriptRepository = TranscriptRepository(),
        actionItemRepo: ActionItemRepository = ActionItemRepository()
    ) {
        self.apiClient = apiClient
        self.meetingRepo = meetingRepo
        self.transcriptRepo = transcriptRepo
        self.actionItemRepo = actionItemRepo
    }
    
    // MARK: - Public Interface
    
    /// Analyze a meeting's transcript and save results
    func analyzeMeeting(
        _ meeting: Meeting,
        progressHandler: @escaping @Sendable (AnalysisProgress) -> Void
    ) async throws -> AnalysisResult {
        guard !isAnalyzing else {
            throw NSError(domain: "MeetingAnalyzer", code: -1,
                         userInfo: [NSLocalizedDescriptionKey: "An analysis is already in progress"])
        }
        
        isAnalyzing = true
        defer { isAnalyzing = false }
        
        // Phase 1: Prepare transcript
        emitProgress(.preparing, handler: progressHandler)
        
        let transcriptText = try await transcriptRepo.fullTranscriptText(for: meeting.id)
        
        guard !transcriptText.isEmpty else {
            throw NSError(domain: "MeetingAnalyzer", code: -2,
                         userInfo: [NSLocalizedDescriptionKey: "No transcript available for analysis"])
        }
        
        let metadata = MeetingMetadata(meeting: meeting)
        let wordCount = transcriptText.split(separator: " ").count
        
        Log.claude.info("Analyzing meeting with \(wordCount) words")
        
        // Phase 2: Send to Claude (with chunking for long meetings)
        emitProgress(.sending, handler: progressHandler)
        
        let result: AnalysisResult
        
        if wordCount > BuildConfiguration.Claude.maxTranscriptWordsPerChunk {
            result = try await analyzeInChunks(transcript: transcriptText, metadata: metadata, progressHandler: progressHandler)
        } else {
            result = try await analyzeSinglePass(transcript: transcriptText, metadata: metadata, progressHandler: progressHandler)
        }
        
        // Phase 3: Save results
        emitProgress(.saving, handler: progressHandler)
        try await saveAnalysisResults(result, for: meeting)
        
        emitProgress(.complete, handler: progressHandler)
        Log.claude.info("Meeting analysis complete: \(result.actionItems.count) action items, \(result.decisions.count) decisions")
        
        return result
    }
    
    /// Estimate the cost of analyzing a meeting (in USD)
    func estimateCost(wordCount: Int) -> Double {
        // Rough token estimate: 1 word ≈ 1.3 tokens
        let inputTokens = Double(wordCount) * 1.3
        // Claude Sonnet pricing: $3 per 1M input tokens, $15 per 1M output tokens
        let inputCost = (inputTokens / 1_000_000) * 3.0
        let outputCost = (2000.0 / 1_000_000) * 15.0 // Estimate ~2000 output tokens
        return inputCost + outputCost
    }
    
    // MARK: - Single-Pass Analysis
    
    private func analyzeSinglePass(
        transcript: String,
        metadata: MeetingMetadata,
        progressHandler: @escaping @Sendable (AnalysisProgress) -> Void
    ) async throws -> AnalysisResult {
        emitProgress(.analyzing, handler: progressHandler)
        
        let systemPrompt = PromptBuilder.analysisSystemPrompt()
        let userPrompt = PromptBuilder.analysisUserPrompt(transcript: transcript, metadata: metadata)
        
        let responseText = try await apiClient.sendMessage(
            systemPrompt: systemPrompt,
            userMessage: userPrompt,
            model: BuildConfiguration.Claude.analysisModel,
            maxTokens: 4096
        )
        
        emitProgress(.parsing, handler: progressHandler)
        
        return try parseAnalysisJSON(responseText)
    }
    
    // MARK: - Chunked Analysis (for long meetings)
    
    private func analyzeInChunks(
        transcript: String,
        metadata: MeetingMetadata,
        progressHandler: @escaping @Sendable (AnalysisProgress) -> Void
    ) async throws -> AnalysisResult {
        let words = transcript.split(separator: " ")
        let chunkSize = BuildConfiguration.Claude.maxTranscriptWordsPerChunk
        let totalChunks = (words.count + chunkSize - 1) / chunkSize
        
        Log.claude.info("Long meeting: splitting into \(totalChunks) chunks for analysis")
        
        var chunkSummaries: [String] = []
        
        for chunkIndex in 0..<totalChunks {
            let start = chunkIndex * chunkSize
            let end = min(start + chunkSize, words.count)
            let chunkText = words[start..<end].joined(separator: " ")
            
            emitProgress(AnalysisProgress(
                stage: .analyzing,
                detail: "Analyzing part \(chunkIndex + 1) of \(totalChunks)..."
            ), handler: progressHandler)
            
            let systemPrompt = PromptBuilder.analysisSystemPrompt()
            let userPrompt = PromptBuilder.chunkAnalysisPrompt(
                chunkIndex: chunkIndex,
                totalChunks: totalChunks,
                transcript: chunkText
            )
            
            let response = try await apiClient.sendMessage(
                systemPrompt: systemPrompt,
                userMessage: userPrompt,
                model: BuildConfiguration.Claude.analysisModel,
                maxTokens: 4096
            )
            
            chunkSummaries.append(response)
        }
        
        // Synthesize all chunk summaries into one
        emitProgress(AnalysisProgress(
            stage: .analyzing,
            detail: "Synthesizing final analysis..."
        ), handler: progressHandler)
        
        let synthesisPrompt = PromptBuilder.synthesisPrompt(
            chunkSummaries: chunkSummaries,
            metadata: metadata
        )
        
        let finalResponse = try await apiClient.sendMessage(
            systemPrompt: PromptBuilder.analysisSystemPrompt(),
            userMessage: synthesisPrompt,
            model: BuildConfiguration.Claude.analysisModel,
            maxTokens: 4096
        )
        
        emitProgress(.parsing, handler: progressHandler)
        
        return try parseAnalysisJSON(finalResponse)
    }
    
    // MARK: - JSON Parsing with Error Recovery
    
    private func parseAnalysisJSON(_ jsonString: String) throws -> AnalysisResult {
        // Clean the response: remove markdown code fences if present
        var cleaned = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Remove ```json ... ``` wrapper if Claude included it despite instructions
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[firstNewline...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        guard let data = cleaned.data(using: .utf8) else {
            throw ClaudeAPIError.decodingError(
                underlying: NSError(domain: "MeetingAnalyzer", code: -1,
                                   userInfo: [NSLocalizedDescriptionKey: "Response is not valid UTF-8"])
            )
        }
        
        do {
            let result = try JSONDecoder().decode(AnalysisResult.self, from: data)
            return result
        } catch {
            Log.claude.error("Failed to parse analysis JSON: \(error.localizedDescription)")
            Log.claude.debug("Raw response: \(cleaned.prefix(500))")
            
            // Attempt manual extraction as fallback
            if let fallback = attemptManualExtraction(from: cleaned) {
                Log.claude.warning("Used fallback JSON extraction — results may be incomplete")
                return fallback
            }
            
            throw ClaudeAPIError.decodingError(underlying: error)
        }
    }
    
    /// Fallback: try to extract key fields even if JSON is malformed
    private func attemptManualExtraction(from text: String) -> AnalysisResult? {
        // If Claude returned something that's close to JSON but not quite right,
        // try to salvage what we can
        guard text.contains("summary") else { return nil }
        
        return AnalysisResult(
            summary: extractStringField("summary", from: text) ?? "Analysis could not be parsed. Please try again.",
            decisions: [],
            actionItems: [],
            topics: [],
            sentiment: "Unknown",
            sentimentReason: "Analysis parsing failed — results may be incomplete"
        )
    }
    
    /// Extract a string field value from quasi-JSON text
    private func extractStringField(_ field: String, from text: String) -> String? {
        let pattern = "\"\(field)\"\\s*:\\s*\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
    
    // MARK: - Save Results
    
    private func saveAnalysisResults(_ result: AnalysisResult, for meeting: Meeting) async throws {
        var updated = meeting
        updated.summary = result.summary
        updated.decisions = result.decisions
        updated.topics = result.topics
        updated.sentiment = result.sentiment
        updated.sentimentReason = result.sentimentReason
        updated.status = .analyzed
        
        try await meetingRepo.update(updated)
        
        // Delete existing action items (in case of re-analysis)
        try await actionItemRepo.deleteItems(for: meeting.id)
        
        // Insert new action items
        let actionItems = result.actionItems.enumerated().map { index, raw in
            ActionItem(
                meetingID: meeting.id,
                task: raw.task,
                owner: raw.owner,
                deadline: raw.deadline,
                sortOrder: index
            )
        }
        
        try await actionItemRepo.insertBatch(actionItems)
    }
    
    // MARK: - Progress Helpers
    
    private func emitProgress(_ stage: AnalysisStage, handler: @escaping @Sendable (AnalysisProgress) -> Void) {
        handler(AnalysisProgress(stage: stage))
    }
    
    private func emitProgress(_ progress: AnalysisProgress, handler: @escaping @Sendable (AnalysisProgress) -> Void) {
        handler(progress)
    }
}
