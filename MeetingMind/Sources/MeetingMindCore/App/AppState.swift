import Foundation
import SwiftUI

// MARK: - AppState
// Central observable state for the entire application.
// All UI reads from here. All state changes flow through coordinators → AppState → Views.
// Views never directly call repositories or API clients.

/// The recording state machine
enum RecordingState: Sendable, Equatable {
    case idle
    case recording
    case stopping
    case processing
    
    var isActive: Bool { self == .recording }
}

@MainActor
@Observable
final class AppState {
    
    // MARK: - Meeting Library
    
    /// All meetings from the database
    var meetings: [Meeting] = []
    
    /// Currently selected meeting (for detail view)
    var selectedMeetingID: UUID?
    
    /// Selected meeting object
    var selectedMeeting: Meeting? {
        meetings.first { $0.id == selectedMeetingID }
    }
    
    /// Search query for filtering meetings
    var searchQuery: String = ""
    
    /// Filtered meetings based on search query
    var filteredMeetings: [Meeting] {
        guard !searchQuery.isEmpty else { return meetings }
        return meetings.filter { meeting in
            meeting.title.localizedCaseInsensitiveContains(searchQuery)
        }
    }
    
    /// Meetings grouped for the sidebar
    var groupedMeetings: [(title: String, meetings: [Meeting])] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        
        var todayMeetings: [Meeting] = []
        var thisWeekMeetings: [Meeting] = []
        var earlierMeetings: [Meeting] = []
        
        for meeting in filteredMeetings {
            let meetingDay = calendar.startOfDay(for: meeting.startDate)
            
            if meetingDay == today {
                todayMeetings.append(meeting)
            } else if meetingDay >= weekAgo {
                thisWeekMeetings.append(meeting)
            } else {
                earlierMeetings.append(meeting)
            }
        }
        
        var groups: [(String, [Meeting])] = []
        if !todayMeetings.isEmpty { groups.append(("Today", todayMeetings)) }
        if !thisWeekMeetings.isEmpty { groups.append(("This Week", thisWeekMeetings)) }
        if !earlierMeetings.isEmpty { groups.append(("Earlier", earlierMeetings)) }
        
        return groups
    }
    
    // MARK: - Recording State
    
    /// Current recording state
    var recordingState: RecordingState = .idle
    
    /// The meeting currently being recorded (may differ from selected meeting)
    var recordingMeetingID: UUID?
    
    /// Live transcript segments during recording
    var liveTranscriptSegments: [TranscriptEntry] = []
    
    /// Live word count during recording
    var liveWordCount: Int = 0
    
    /// Recording duration (updated by timer)
    var recordingDuration: TimeInterval = 0
    
    /// Last two lines of live transcript (for mini bar)
    var lastTranscriptLines: String {
        let recent = liveTranscriptSegments.suffix(2)
        return recent.map(\.text).joined(separator: " ")
    }
    
    // MARK: - Analysis State
    
    /// Current analysis progress
    var analysisProgress: AnalysisProgress?
    
    /// Whether analysis is in progress
    var isAnalyzing: Bool { analysisProgress != nil && analysisProgress?.stage != .complete && analysisProgress?.stage != .failed }
    
    // MARK: - Q&A State
    
    /// Q&A conversation messages
    var qaConversation: [QAMessage] = []
    
    /// Whether a Q&A question is being processed
    var isQAProcessing: Bool = false
    
    /// Whether the Q&A panel is visible
    var isQAPanelVisible: Bool = false
    
    // MARK: - Detail View State
    
    /// Currently selected tab in the detail view
    var selectedDetailTab: DetailTab = .summary
    
    /// Transcript segments for the selected meeting
    var selectedMeetingSegments: [TranscriptSegment] = []
    
    /// Action items for the selected meeting
    var selectedMeetingActionItems: [ActionItem] = []
    
    // MARK: - UI State
    
    /// Whether the recording mini bar should be shown
    var showRecordingMiniBar: Bool = false
    
    /// Whether onboarding should be shown
    var showOnboarding: Bool {
        !UserDefaults.standard.bool(forKey: BuildConfiguration.UserDefaultsKey.onboardingCompleted)
    }
    
    /// Whether to show the paywall
    var showPaywall: Bool = false
    
    /// Alert message
    var alertMessage: String?
    var showAlert: Bool = false
    
    /// Recovery alert for abandoned recordings
    var abandonedMeetings: [Meeting] = []
    var showRecoveryAlert: Bool = false
    
    // MARK: - Capture State Info
    
    /// Description of current capture sources
    var captureStateDescription: String = ""
    
    // MARK: - Methods
    
    func showError(_ message: String) {
        alertMessage = message
        showAlert = true
    }
    
    func addLiveSegment(_ entry: TranscriptEntry) {
        if entry.isFinal {
            // Replace any partial with the same approximate time
            liveTranscriptSegments.removeAll { segment in
                !segment.isFinal &&
                abs(segment.startTime - entry.startTime) < 2.0
            }
        }
        liveTranscriptSegments.append(entry)
        liveWordCount = liveTranscriptSegments.reduce(0) { $0 + $1.text.split(separator: " ").count }
    }
}

/// Detail view tab options
enum DetailTab: String, CaseIterable, Identifiable {
    case summary = "Summary"
    case transcript = "Transcript"
    case actions = "Actions"
    
    var id: String { rawValue }
    
    var symbolName: String {
        switch self {
        case .summary: return "doc.text"
        case .transcript: return "text.alignleft"
        case .actions: return "checklist"
        }
    }
}
