import Foundation

// MARK: - AnalysisResult
// Codable struct matching the JSON schema Claude returns.
// This is the structured output from post-meeting analysis.

/// The complete analysis result from Claude
struct AnalysisResult: Codable, Sendable, Equatable {
    /// A paragraph summary of the meeting (NOT bullet points)
    let summary: String
    
    /// Decisions that were made (things agreed upon)
    let decisions: [String]
    
    /// Action items with task, owner, and deadline
    let actionItems: [RawActionItem]
    
    /// Topic tags (3-7)
    let topics: [String]
    
    /// Meeting sentiment/tone (e.g., "Constructive", "Tense", "Productive")
    let sentiment: String
    
    /// Brief explanation of why that sentiment was chosen
    let sentimentReason: String?
}

/// A raw action item as extracted by Claude (all strings, not parsed)
struct RawActionItem: Codable, Sendable, Equatable {
    /// The task description
    let task: String
    
    /// The assigned owner (may be "unassigned" or a name)
    let owner: String?
    
    /// The deadline as natural language (may be "not specified")
    let deadline: String?
}

// MARK: - Q&A Message

/// A message in the Q&A conversation
struct QAMessage: Identifiable, Sendable {
    let id: UUID
    let role: QARole
    let content: String
    let model: String?
    let timestamp: Date
    
    init(role: QARole, content: String, model: String? = nil) {
        self.id = UUID()
        self.role = role
        self.content = content
        self.model = model
        self.timestamp = Date()
    }
}

/// Role in a Q&A conversation
enum QARole: String, Sendable {
    case user = "user"
    case assistant = "assistant"
    case system = "system"
}

// MARK: - Analysis Progress

/// Progress stages for the analysis pipeline
enum AnalysisStage: String, Sendable, CustomStringConvertible {
    case preparing = "Preparing transcript..."
    case transcribing = "Transcribing audio..."
    case sending = "Sending to Claude..."
    case analyzing = "Analyzing meeting content..."
    case parsing = "Parsing structured results..."
    case saving = "Saving analysis..."
    case complete = "Analysis complete"
    case failed = "Analysis failed"
    
    var description: String { rawValue }
    
    /// Numeric progress for this stage (0.0 to 1.0)
    var progressValue: Double {
        switch self {
        case .preparing: return 0.1
        case .transcribing: return 0.2
        case .sending: return 0.4
        case .analyzing: return 0.6
        case .parsing: return 0.8
        case .saving: return 0.9
        case .complete: return 1.0
        case .failed: return 0.0
        }
    }
}

struct AnalysisProgress: Sendable {
    let stage: AnalysisStage
    let detail: String?
    
    /// Progress as a percentage (0.0 to 1.0)
    var percentage: Double {
        stage.progressValue
    }
    
    init(stage: AnalysisStage, detail: String? = nil) {
        self.stage = stage
        self.detail = detail
    }
}
