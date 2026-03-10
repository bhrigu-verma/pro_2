import Foundation
import GRDB

// MARK: - Meeting
// The core data model representing a recorded meeting.
// Uses GRDB for SQLite persistence with full Codable support.

struct Meeting: Identifiable, Codable, Sendable, Equatable {
    
    /// Unique identifier
    var id: UUID
    
    /// User-editable title (defaults to calendar event title or "Untitled Meeting")
    var title: String
    
    /// When the recording started
    var startDate: Date
    
    /// When the recording ended (nil if still recording)
    var endDate: Date?
    
    /// Duration in seconds (computed from start/end, or live from recording)
    var duration: TimeInterval {
        guard let end = endDate else {
            return Date().timeIntervalSince(startDate)
        }
        return end.timeIntervalSince(startDate)
    }
    
    /// Current lifecycle status
    var status: MeetingStatus
    
    /// Path to the audio recording file (relative to Recordings directory)
    var audioFilePath: String?
    
    /// Whether audio file exists on disk
    var hasAudioFile: Bool {
        guard let path = audioFilePath else { return false }
        let fullPath = BuildConfiguration.Paths.recordingsDirectory.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: fullPath.path)
    }
    
    /// Summary paragraph from Claude analysis
    var summary: String?
    
    /// Decisions made during the meeting (JSON array)
    var decisionsJSON: String?
    
    /// Topic tags (JSON array)
    var topicsJSON: String?
    
    /// Meeting sentiment/tone
    var sentiment: String?
    
    /// Sentiment reasoning
    var sentimentReason: String?
    
    /// Associated calendar event ID (from EventKit)
    var calendarEventID: String?
    
    /// Total word count of the transcript
    var wordCount: Int
    
    /// Which transcription engine was used
    var transcriptionEngine: String?
    
    /// Error message if status is .failed
    var errorMessage: String?
    
    /// Creation timestamp
    var createdAt: Date
    
    /// Last modification timestamp
    var updatedAt: Date
    
    // MARK: - Computed Properties
    
    /// Decisions as an array
    var decisions: [String] {
        get {
            guard let json = decisionsJSON,
                  let data = json.data(using: .utf8),
                  let array = try? JSONDecoder().decode([String].self, from: data) else {
                return []
            }
            return array
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8) {
                decisionsJSON = json
            }
        }
    }
    
    /// Topics as an array
    var topics: [String] {
        get {
            guard let json = topicsJSON,
                  let data = json.data(using: .utf8),
                  let array = try? JSONDecoder().decode([String].self, from: data) else {
                return []
            }
            return array
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8) {
                topicsJSON = json
            }
        }
    }
    
    /// Duration formatted as human-readable string
    var formattedDuration: String {
        let totalSeconds = Int(duration)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%d:%02d", minutes, seconds)
        }
    }
    
    // MARK: - Initialization
    
    /// Create a new meeting (for starting a recording)
    init(title: String = "Untitled Meeting") {
        self.id = UUID()
        self.title = title
        self.startDate = Date()
        self.endDate = nil
        self.status = .recording
        self.audioFilePath = nil
        self.summary = nil
        self.decisionsJSON = nil
        self.topicsJSON = nil
        self.sentiment = nil
        self.sentimentReason = nil
        self.calendarEventID = nil
        self.wordCount = 0
        self.transcriptionEngine = nil
        self.errorMessage = nil
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - GRDB Record Conformance

extension Meeting: FetchableRecord, PersistableRecord, TableRecord {
    static let databaseTableName = "meetings"
    
    /// Define the database columns
    enum Columns: String, ColumnExpression {
        case id, title, startDate, endDate, status, audioFilePath
        case summary, decisionsJSON, topicsJSON, sentiment, sentimentReason
        case calendarEventID, wordCount, transcriptionEngine, errorMessage
        case createdAt, updatedAt
    }
}
