import Foundation
import EventKit

// MARK: - CalendarIntegration
// Reads calendar events to match recordings with scheduled meetings.
// Read-only access — never modifies calendar events.
//
// Key design decisions:
// - Search window: ±30 minutes from recording start
// - Returns candidates for user confirmation (no auto-matching)
// - Handles multiple matches with a candidate list
// - Graceful degradation: works perfectly without calendar access

/// A calendar event match candidate
struct CalendarEventCandidate: Identifiable, Sendable {
    let id: String // EKEvent eventIdentifier
    let title: String
    let startDate: Date
    let endDate: Date
    let calendarName: String
    let attendees: [String]
    let location: String?
    let notes: String?
    
    var formattedTimeRange: String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return "\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))"
    }
}

/// Calendar integration errors
enum CalendarError: LocalizedError {
    case accessDenied
    case accessRestricted
    case eventNotFound
    
    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "Calendar access was denied. Please grant access in System Settings → Privacy & Security → Calendars."
        case .accessRestricted:
            return "Calendar access is restricted on this device."
        case .eventNotFound:
            return "The calendar event could not be found."
        }
    }
}

/// Calendar integration for matching meetings to events
actor CalendarIntegration {
    
    // MARK: - Properties
    
    private let eventStore = EKEventStore()
    
    /// Whether calendar access has been granted
    private(set) var hasAccess = false
    
    // MARK: - Permission
    
    /// Request calendar access
    func requestAccess() async throws -> Bool {
        if #available(macOS 14.0, *) {
            let granted = try await eventStore.requestFullAccessToEvents()
            hasAccess = granted
            return granted
        } else {
            let granted = try await eventStore.requestAccess(to: .event)
            hasAccess = granted
            return granted
        }
    }
    
    /// Check current access status without prompting
    func checkAccess() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        hasAccess = (status == .authorized) || {
            if #available(macOS 14.0, *) {
                return status == .fullAccess
            }
            return false
        }()
        return hasAccess
    }
    
    // MARK: - Event Matching
    
    /// Find calendar events that match a recording time
    /// Searches ±30 minutes from the given time
    func findMatchingEvents(around date: Date) async throws -> [CalendarEventCandidate] {
        guard hasAccess || checkAccess() else {
            throw CalendarError.accessDenied
        }
        
        let searchStart = date.addingTimeInterval(-30 * 60) // 30 minutes before
        let searchEnd = date.addingTimeInterval(30 * 60)     // 30 minutes after
        
        let predicate = eventStore.predicateForEvents(
            withStart: searchStart,
            end: searchEnd,
            calendars: nil // Search all calendars
        )
        
        let events = eventStore.events(matching: predicate)
        
        let candidates = events.compactMap { event -> CalendarEventCandidate? in
            // Skip all-day events
            guard !event.isAllDay else { return nil }
            
            // Skip cancelled events
            guard event.status != .canceled else { return nil }
            
            return CalendarEventCandidate(
                id: event.eventIdentifier,
                title: event.title ?? "Untitled Event",
                startDate: event.startDate,
                endDate: event.endDate,
                calendarName: event.calendar?.title ?? "",
                attendees: event.attendees?.compactMap { $0.name } ?? [],
                location: event.location,
                notes: event.notes
            )
        }
        
        // Sort by proximity to the search date
        return candidates.sorted { a, b in
            abs(a.startDate.timeIntervalSince(date)) < abs(b.startDate.timeIntervalSince(date))
        }
    }
    
    /// Get the title of a specific calendar event by ID
    func eventTitle(for eventID: String) -> String? {
        guard checkAccess() else { return nil }
        return eventStore.event(withIdentifier: eventID)?.title
    }
    
    /// Get available calendars for filtering
    func availableCalendars() -> [(identifier: String, title: String, color: String)] {
        guard checkAccess() else { return [] }
        
        return eventStore.calendars(for: .event).map { cal in
            (
                identifier: cal.calendarIdentifier,
                title: cal.title,
                color: cal.cgColor?.components?.description ?? ""
            )
        }
    }
}
