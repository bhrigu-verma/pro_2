import Foundation
import GRDB

// MARK: - ActionItem
// An action item extracted from meeting analysis.
// Can be linked to Apple Reminders.

struct ActionItem: Identifiable, Codable, Sendable, Equatable {
    
    /// Unique identifier
    var id: UUID
    
    /// The meeting this action item belongs to
    var meetingID: UUID
    
    /// The task description
    var task: String
    
    /// The assigned owner (may be nil if not mentioned)
    var owner: String?
    
    /// The deadline as a string (may be nil, unparsed from natural language)
    var deadline: String?
    
    /// Whether this item has been completed
    var isCompleted: Bool
    
    /// Associated Apple Reminders identifier (if exported)
    var reminderID: String?
    
    /// Order within the meeting's action items
    var sortOrder: Int
    
    /// Creation timestamp
    var createdAt: Date
    
    // MARK: - Initialization
    
    init(
        meetingID: UUID,
        task: String,
        owner: String? = nil,
        deadline: String? = nil,
        sortOrder: Int = 0
    ) {
        self.id = UUID()
        self.meetingID = meetingID
        self.task = task
        self.owner = owner
        self.deadline = deadline
        self.isCompleted = false
        self.reminderID = nil
        self.sortOrder = sortOrder
        self.createdAt = Date()
    }
}

// MARK: - GRDB Record Conformance

extension ActionItem: FetchableRecord, PersistableRecord, TableRecord {
    static let databaseTableName = "action_items"
    
    enum Columns: String, ColumnExpression {
        case id, meetingID, task, owner, deadline
        case isCompleted, reminderID, sortOrder, createdAt
    }
}
