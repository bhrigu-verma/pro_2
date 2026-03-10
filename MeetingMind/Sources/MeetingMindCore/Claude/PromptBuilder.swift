import Foundation

// MARK: - PromptBuilder
// All prompts in one place for easy testing and iteration.
// Prompts are deterministic constants — no runtime computation.

enum PromptBuilder {
    
    // MARK: - Analysis Prompt
    
    /// Build the system prompt for meeting analysis
    static func analysisSystemPrompt() -> String {
        """
        You are MeetingMind, an expert meeting analyst. You analyze meeting transcripts and produce structured notes.
        
        Your analysis must be:
        - Accurate: Only include information that was actually discussed
        - Concise: Summarize, don't repeat the transcript
        - Actionable: Decisions and action items must be specific enough to act on
        - Neutral: Don't add opinions or interpretations not supported by the transcript
        
        CRITICAL RULES:
        1. The summary must be a flowing paragraph, NOT bullet points
        2. Decisions are things that were AGREED UPON, not just discussed
        3. Action items must have a clear task — vague mentions ("we should think about X") are NOT action items
        4. If no owner was mentioned for an action item, set owner to null
        5. If no deadline was mentioned, set deadline to null
        6. Topics should be 3-7 high-level tags, not full sentences
        7. Sentiment should be one word (e.g., "Productive", "Tense", "Collaborative", "Unfocused")
        
        You MUST respond with valid JSON matching this exact schema:
        {
            "summary": "A paragraph summarizing the meeting...",
            "decisions": ["Decision 1", "Decision 2"],
            "actionItems": [
                {"task": "Do X", "owner": "John" | null, "deadline": "by Friday" | null}
            ],
            "topics": ["Topic 1", "Topic 2", "Topic 3"],
            "sentiment": "Productive",
            "sentimentReason": "Brief explanation of why"
        }
        
        Respond ONLY with the JSON object. No markdown, no code fences, no explanation.
        """
    }
    
    /// Build the user prompt for meeting analysis
    static func analysisUserPrompt(transcript: String, metadata: MeetingMetadata) -> String {
        var prompt = "Analyze this meeting transcript and produce structured notes.\n\n"
        
        prompt += "MEETING METADATA:\n"
        prompt += "- Date: \(metadata.dateString)\n"
        prompt += "- Duration: \(metadata.durationString)\n"
        
        if let title = metadata.title {
            prompt += "- Title: \(title)\n"
        }
        
        if let attendees = metadata.attendees, !attendees.isEmpty {
            prompt += "- Attendees: \(attendees.joined(separator: ", "))\n"
        }
        
        prompt += "\nTRANSCRIPT:\n"
        prompt += transcript
        
        return prompt
    }
    
    /// Build the analysis prompt for a chunk of a long meeting
    static func chunkAnalysisPrompt(chunkIndex: Int, totalChunks: Int, transcript: String) -> String {
        """
        This is part \(chunkIndex + 1) of \(totalChunks) of a long meeting transcript.
        Summarize the key points, decisions, and action items from this section ONLY.
        
        Respond with JSON:
        {
            "summary": "Summary of this section...",
            "decisions": [],
            "actionItems": [],
            "topics": [],
            "keyPoints": ["Point 1", "Point 2"]
        }
        
        TRANSCRIPT (Part \(chunkIndex + 1)/\(totalChunks)):
        \(transcript)
        """
    }
    
    /// Build the synthesis prompt for combining chunk summaries
    static func synthesisPrompt(chunkSummaries: [String], metadata: MeetingMetadata) -> String {
        var prompt = """
        You previously analyzed a long meeting in parts. Below are the summaries of each part.
        Now synthesize them into a single coherent analysis of the ENTIRE meeting.
        
        MEETING METADATA:
        - Date: \(metadata.dateString)
        - Duration: \(metadata.durationString)
        
        """
        
        if let title = metadata.title {
            prompt += "- Title: \(title)\n"
        }
        
        prompt += "\nPART SUMMARIES:\n"
        for (index, summary) in chunkSummaries.enumerated() {
            prompt += "\n--- Part \(index + 1) ---\n\(summary)\n"
        }
        
        prompt += """
        
        Respond with a SINGLE unified JSON analysis matching this schema:
        {
            "summary": "A paragraph summarizing the ENTIRE meeting...",
            "decisions": ["All decisions from all parts"],
            "actionItems": [{"task": "...", "owner": "..." | null, "deadline": "..." | null}],
            "topics": ["3-7 overall topics"],
            "sentiment": "Overall tone",
            "sentimentReason": "Why"
        }
        """
        
        return prompt
    }
    
    // MARK: - Q&A Prompt
    
    /// Build the system prompt for Q&A
    static func qaSystemPrompt() -> String {
        """
        You are MeetingMind's Q&A assistant. You answer questions about meeting transcripts.
        
        Rules:
        1. Only answer based on what's in the transcript — never make up information
        2. If the answer isn't in the transcript, say so clearly
        3. Quote relevant parts of the transcript when helpful
        4. Be concise — this is a quick Q&A, not an essay
        5. If asked about something ambiguous, ask for clarification
        6. Use timestamps from the transcript when referencing specific moments
        """
    }
    
    /// Build the user prompt for Q&A with transcript context
    static func qaUserPrompt(
        transcript: String,
        conversationHistory: [QAMessage],
        question: String
    ) -> String {
        var prompt = "MEETING TRANSCRIPT:\n\(transcript)\n\n"
        
        if !conversationHistory.isEmpty {
            prompt += "PREVIOUS Q&A IN THIS SESSION:\n"
            for msg in conversationHistory.suffix(BuildConfiguration.Claude.maxQATurns * 2) {
                let role = msg.role == .user ? "Question" : "Answer"
                prompt += "\(role): \(msg.content)\n\n"
            }
        }
        
        prompt += "NEW QUESTION: \(question)"
        
        return prompt
    }
    
    // MARK: - Model Routing for Q&A
    
    /// Determine which Claude model to use for a Q&A question
    /// Complex questions → Sonnet; simple factual → Haiku
    static func routeQAModel(for question: String) -> String {
        let complexIndicators = [
            "why", "explain", "compare", "analyze", "what do you think",
            "summarize", "how would", "what if", "implications",
            "relationship between", "contrast", "evaluate", "assess"
        ]
        
        let lowered = question.lowercased()
        let isComplex = complexIndicators.contains { lowered.contains($0) }
        
        return isComplex ? BuildConfiguration.Claude.analysisModel : BuildConfiguration.Claude.qaModel
    }
}

// MARK: - Meeting Metadata for Prompts

struct MeetingMetadata: Sendable {
    let title: String?
    let dateString: String
    let durationString: String
    let attendees: [String]?
    
    init(title: String?, dateString: String, durationString: String, attendees: [String]?) {
        self.title = title
        self.dateString = dateString
        self.durationString = durationString
        self.attendees = attendees
    }
    
    init(meeting: Meeting) {
        self.title = meeting.title != "Untitled Meeting" ? meeting.title : nil
        
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        self.dateString = formatter.string(from: meeting.startDate)
        self.durationString = meeting.formattedDuration
        self.attendees = nil // Could be populated from calendar event
    }
}
