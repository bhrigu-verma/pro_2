import Foundation
import GRDB

// MARK: - TranscriptSegment
// A single segment of transcribed speech, linked to a meeting.
// Stored incrementally during recording — crash-safe.

struct TranscriptSegment: Identifiable, Codable, Sendable, Equatable {
    
    /// Unique identifier
    var id: UUID
    
    /// The meeting this segment belongs to
    var meetingID: UUID
    
    /// The transcribed text
    var text: String
    
    /// Start time relative to meeting start (seconds)
    var startTime: TimeInterval
    
    /// End time relative to meeting start (seconds)
    var endTime: TimeInterval
    
    /// Speaker label ("You", "Remote", "Mixed")
    var speaker: String
    
    /// Whether this is a finalized segment (not a partial result)
    var isFinal: Bool
    
    /// Which engine produced this segment
    var engine: String
    
    /// Confidence score (0.0 - 1.0)
    var confidence: Float
    
    /// Sequence order within the meeting
    var sequenceIndex: Int
    
    /// Creation timestamp
    var createdAt: Date
    
    // MARK: - Computed Properties
    
    /// Formatted timestamp for display
    var formattedTimestamp: String {
        let totalSeconds = Int(startTime)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    // MARK: - Initialization
    
    init(
        meetingID: UUID,
        text: String,
        startTime: TimeInterval,
        endTime: TimeInterval,
        speaker: String,
        isFinal: Bool,
        engine: TranscriptionMode,
        confidence: Float,
        sequenceIndex: Int
    ) {
        self.id = UUID()
        self.meetingID = meetingID
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.speaker = speaker
        self.isFinal = isFinal
        self.engine = engine.rawValue
        self.confidence = confidence
        self.sequenceIndex = sequenceIndex
        self.createdAt = Date()
    }
    
    /// Create from a TranscriptEntry
    init(meetingID: UUID, entry: TranscriptEntry, sequenceIndex: Int) {
        self.id = entry.id
        self.meetingID = meetingID
        self.text = entry.text
        self.startTime = entry.startTime
        self.endTime = entry.endTime
        self.speaker = entry.speaker
        self.isFinal = entry.isFinal
        self.engine = entry.engine.rawValue
        self.confidence = entry.confidence
        self.sequenceIndex = sequenceIndex
        self.createdAt = Date()
    }
}

// MARK: - GRDB Record Conformance

extension TranscriptSegment: FetchableRecord, PersistableRecord, TableRecord {
    static let databaseTableName = "transcript_segments"
    
    enum Columns: String, ColumnExpression {
        case id, meetingID, text, startTime, endTime, speaker
        case isFinal, engine, confidence, sequenceIndex, createdAt
    }
}
