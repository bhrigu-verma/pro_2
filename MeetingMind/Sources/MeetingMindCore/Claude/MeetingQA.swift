import Foundation

// MARK: - MeetingQA
// In-meeting and post-meeting Q&A powered by Claude.
// Users ask questions about the meeting transcript and get grounded answers.
//
// Key design decisions:
// - Maintains conversation history for follow-up questions
// - Routes to Haiku (fast) or Sonnet (complex) based on question complexity
// - Caps conversation at 10 turns to control token cost
// - Streams response for real-time display

actor MeetingQA {
    
    // MARK: - Properties
    
    private let apiClient: ClaudeAPIClient
    
    /// Conversation history for the current meeting
    private var conversationHistory: [QAMessage] = []
    
    /// The meeting ID currently being discussed
    private(set) var currentMeetingID: UUID?
    
    /// Current transcript text (may grow during live recording)
    private var currentTranscript: String = ""
    
    /// Whether a question is currently being processed
    private(set) var isProcessing = false
    
    // MARK: - Initialization
    
    init(apiClient: ClaudeAPIClient = ClaudeAPIClient()) {
        self.apiClient = apiClient
    }
    
    // MARK: - Public Interface
    
    /// Set the meeting context for Q&A
    func setMeeting(id: UUID, transcript: String) {
        if currentMeetingID != id {
            // New meeting — clear conversation history
            conversationHistory = []
        }
        currentMeetingID = id
        currentTranscript = transcript
    }
    
    /// Update the transcript (for live recording Q&A)
    func updateTranscript(_ transcript: String) {
        currentTranscript = transcript
    }
    
    /// Ask a question about the current meeting
    func ask(question: String) async throws -> QAMessage {
        guard !currentTranscript.isEmpty else {
            return QAMessage(
                role: .assistant,
                content: "There's no transcript available yet. Please wait for some speech to be transcribed.",
                model: nil
            )
        }
        
        guard !isProcessing else {
            throw NSError(domain: "MeetingQA", code: -1,
                         userInfo: [NSLocalizedDescriptionKey: "A question is already being processed"])
        }
        
        isProcessing = true
        defer { isProcessing = false }
        
        // Add user's question to history
        let userMessage = QAMessage(role: .user, content: question)
        conversationHistory.append(userMessage)
        
        // Determine which model to use
        let model = PromptBuilder.routeQAModel(for: question)
        
        Log.claude.info("Q&A question routed to \(model): \(question.prefix(50))...")
        
        // Build the prompt
        let systemPrompt = PromptBuilder.qaSystemPrompt()
        let userPrompt = PromptBuilder.qaUserPrompt(
            transcript: currentTranscript,
            conversationHistory: Array(conversationHistory.dropLast()), // Exclude current question (it's in userPrompt)
            question: question
        )
        
        do {
            let responseText = try await apiClient.sendMessage(
                systemPrompt: systemPrompt,
                userMessage: userPrompt,
                model: model,
                maxTokens: 2048
            )
            
            let response = QAMessage(
                role: .assistant,
                content: responseText,
                model: model
            )
            
            conversationHistory.append(response)
            
            // Trim conversation history if it's getting too long
            trimHistory()
            
            return response
            
        } catch {
            // Remove the question from history since it wasn't answered
            conversationHistory.removeLast()
            throw error
        }
    }
    
    /// Get the current conversation history
    func getHistory() -> [QAMessage] {
        conversationHistory
    }
    
    /// Clear the conversation history
    func clearHistory() {
        conversationHistory = []
        Log.claude.info("Q&A conversation history cleared")
    }
    
    // MARK: - Private Methods
    
    /// Trim conversation history to stay within token budget
    private func trimHistory() {
        let maxTurns = BuildConfiguration.Claude.maxQATurns
        // Each turn = 1 user + 1 assistant message
        let maxMessages = maxTurns * 2
        
        if conversationHistory.count > maxMessages {
            let excess = conversationHistory.count - maxMessages
            conversationHistory.removeFirst(excess)
            Log.claude.debug("Trimmed Q&A history to \(maxMessages) messages")
        }
    }
}
