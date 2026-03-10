import Foundation

// MARK: - MeetingStatus
// State machine for a meeting's lifecycle.
// Transitions: recording → processing → analyzed | failed
//              recording → failed (crash during recording)

/// The lifecycle state of a meeting
enum MeetingStatus: String, Codable, Sendable, CaseIterable {
    /// Currently being recorded
    case recording = "recording"
    
    /// Recording finished, transcription/analysis in progress
    case processing = "processing"
    
    /// Transcription complete, ready for analysis
    case transcribed = "transcribed"
    
    /// Analysis complete — full workflow done
    case analyzed = "analyzed"
    
    /// An error occurred during recording, transcription, or analysis
    case failed = "failed"
    
    /// Meeting was cancelled (user cancelled recording)
    case cancelled = "cancelled"
    
    /// Human-readable display name
    var displayName: String {
        switch self {
        case .recording: return "Recording"
        case .processing: return "Processing"
        case .transcribed: return "Transcribed"
        case .analyzed: return "Analyzed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
    
    /// SF Symbol name for status badge
    var symbolName: String {
        switch self {
        case .recording: return "record.circle.fill"
        case .processing: return "arrow.triangle.2.circlepath"
        case .transcribed: return "text.badge.checkmark"
        case .analyzed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }
    
    /// Valid transitions from this state
    var validTransitions: Set<MeetingStatus> {
        switch self {
        case .recording:
            return [.processing, .failed, .cancelled]
        case .processing:
            return [.transcribed, .analyzed, .failed]
        case .transcribed:
            return [.analyzed, .failed]
        case .analyzed:
            return [] // Terminal state
        case .failed:
            return [.processing] // Allow retry
        case .cancelled:
            return [] // Terminal state
        }
    }
    
    /// Check if a transition to the given state is valid
    func canTransition(to newStatus: MeetingStatus) -> Bool {
        validTransitions.contains(newStatus)
    }
}
