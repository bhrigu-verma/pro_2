import Foundation
import EventKit

// MARK: - RemindersIntegration
// Creates reminders from action items identified in meetings.
// Write access to Reminders — user must grant permission.
//
// Key design decisions:
// - Creates one reminder per action item
// - Attempts to parse natural language deadlines into dates
// - Lets user choose which Reminders list to use
// - Only exports items where owner is "me"/"I"/user's name

/// Reminders integration errors
enum RemindersError: LocalizedError {
    case accessDenied
    case noDefaultList
    case creationFailed(underlying: Error)
    
    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "Reminders access was denied. Please grant access in System Settings → Privacy & Security → Reminders."
        case .noDefaultList:
            return "No Reminders list is available. Please create one in the Reminders app."
        case .creationFailed(let error):
            return "Failed to create reminder: \(error.localizedDescription)"
        }
    }
}

/// Reminders integration for creating action item follow-ups
actor RemindersIntegration {
    
    // MARK: - Properties
    
    private let eventStore = EKEventStore()
    private(set) var hasAccess = false
    
    // MARK: - Permission
    
    func requestAccess() async throws -> Bool {
        if #available(macOS 14.0, *) {
            let granted = try await eventStore.requestFullAccessToReminders()
            hasAccess = granted
            return granted
        } else {
            let granted = try await eventStore.requestAccess(to: .reminder)
            hasAccess = granted
            return granted
        }
    }
    
    func checkAccess() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        hasAccess = (status == .authorized) || {
            if #available(macOS 14.0, *) {
                return status == .fullAccess
            }
            return false
        }()
        return hasAccess
    }
    
    // MARK: - Reminder Lists
    
    /// Get available reminder lists
    func availableLists() -> [(identifier: String, title: String)] {
        guard checkAccess() else { return [] }
        
        return eventStore.calendars(for: .reminder).map { cal in
            (identifier: cal.calendarIdentifier, title: cal.title)
        }
    }
    
    /// Get the default reminder list
    func defaultList() -> EKCalendar? {
        guard checkAccess() else { return nil }
        return eventStore.defaultCalendarForNewReminders()
    }
    
    // MARK: - Create Reminders
    
    /// Create a reminder from an action item
    func createReminder(
        from actionItem: ActionItem,
        meetingTitle: String,
        listIdentifier: String? = nil
    ) async throws -> String {
        guard hasAccess || checkAccess() else {
            throw RemindersError.accessDenied
        }
        
        // Find the target list
        let targetList: EKCalendar?
        if let identifier = listIdentifier {
            targetList = eventStore.calendars(for: .reminder)
                .first { $0.calendarIdentifier == identifier }
        } else {
            targetList = defaultList()
        }
        
        guard let list = targetList else {
            throw RemindersError.noDefaultList
        }
        
        // Create the reminder
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = actionItem.task
        reminder.calendar = list
        
        // Set notes with meeting context
        var notes = "From meeting: \(meetingTitle)"
        if let owner = actionItem.owner {
            notes += "\nAssigned to: \(owner)"
        }
        reminder.notes = notes
        
        // Attempt to parse deadline
        if let deadline = actionItem.deadline {
            if let date = parseDeadline(deadline) {
                let components = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: date
                )
                reminder.dueDateComponents = components
            }
        }
        
        // Save
        do {
            try eventStore.save(reminder, commit: true)
            Log.database.info("Created reminder: \(actionItem.task)")
            return reminder.calendarItemIdentifier
        } catch {
            throw RemindersError.creationFailed(underlying: error)
        }
    }
    
    /// Create reminders for multiple action items
    func createReminders(
        from actionItems: [ActionItem],
        meetingTitle: String,
        listIdentifier: String? = nil
    ) async throws -> [UUID: String] {
        var results: [UUID: String] = [:] // ActionItem ID → Reminder ID
        
        for item in actionItems {
            do {
                let reminderID = try await createReminder(
                    from: item,
                    meetingTitle: meetingTitle,
                    listIdentifier: listIdentifier
                )
                results[item.id] = reminderID
            } catch {
                Log.database.warning("Failed to create reminder for action item: \(error.localizedDescription)")
                // Continue with other items — don't fail everything because one reminder failed
            }
        }
        
        return results
    }
    
    // MARK: - Deadline Parsing
    
    /// Attempt to parse a natural language deadline into a Date
    private func parseDeadline(_ deadline: String) -> Date? {
        let lowered = deadline.lowercased().trimmingCharacters(in: .whitespace)
        
        // Common patterns
        let calendar = Calendar.current
        let today = Date()
        
        // "today"
        if lowered == "today" || lowered == "end of day" || lowered == "eod" {
            return calendar.date(bySettingHour: 17, minute: 0, second: 0, of: today)
        }
        
        // "tomorrow"
        if lowered == "tomorrow" {
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) {
                return calendar.date(bySettingHour: 17, minute: 0, second: 0, of: tomorrow)
            }
        }
        
        // "next week"
        if lowered.contains("next week") {
            if let nextWeek = calendar.date(byAdding: .weekOfYear, value: 1, to: today) {
                // Next Monday
                let weekday = calendar.component(.weekday, from: nextWeek)
                let daysToMonday = (9 - weekday) % 7
                return calendar.date(byAdding: .day, value: daysToMonday, to: nextWeek)
            }
        }
        
        // "by Friday", "by Monday", etc.
        let dayNames = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
        for (index, dayName) in dayNames.enumerated() {
            if lowered.contains(dayName) {
                let targetWeekday = index + 2 // Calendar weekday: Sunday=1, Monday=2, ...
                if targetWeekday > 7 { break }
                
                let currentWeekday = calendar.component(.weekday, from: today)
                var daysAhead = targetWeekday - currentWeekday
                if daysAhead <= 0 { daysAhead += 7 }
                
                if let date = calendar.date(byAdding: .day, value: daysAhead, to: today) {
                    return calendar.date(bySettingHour: 17, minute: 0, second: 0, of: date)
                }
            }
        }
        
        // Try DateFormatter as a last resort
        let formatters = [
            "MM/dd/yyyy",
            "MM-dd-yyyy",
            "yyyy-MM-dd",
            "MMMM d, yyyy",
            "MMMM d",
            "MMM d",
        ]
        
        for format in formatters {
            let formatter = DateFormatter()
            formatter.dateFormat = format
            if let date = formatter.date(from: deadline) {
                // If the date is in the past, assume next year
                if date < today {
                    return calendar.date(byAdding: .year, value: 1, to: date)
                }
                return date
            }
        }
        
        return nil
    }
}
