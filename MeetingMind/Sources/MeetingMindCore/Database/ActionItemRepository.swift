import Foundation
import GRDB

// MARK: - ActionItemRepository
// CRUD for action items extracted from meeting analysis.

actor ActionItemRepository {
    
    private let dbManager: DatabaseManager
    
    init(dbManager: DatabaseManager = .shared) {
        self.dbManager = dbManager
    }
    
    // MARK: - Create
    
    /// Insert a single action item
    func insert(_ item: ActionItem) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            try item.insert(db)
        }
    }
    
    /// Batch insert action items from analysis
    func insertBatch(_ items: [ActionItem]) async throws {
        guard !items.isEmpty else { return }
        let pool = try await dbManager.pool()
        try await pool.write { db in
            for item in items {
                try item.insert(db)
            }
        }
        Log.database.info("Inserted \(items.count) action items")
    }
    
    // MARK: - Read
    
    /// Fetch all action items for a meeting, ordered by sort order
    func fetchItems(for meetingID: UUID) async throws -> [ActionItem] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try ActionItem
                .filter(ActionItem.Columns.meetingID == meetingID.uuidString)
                .order(ActionItem.Columns.sortOrder.asc)
                .fetchAll(db)
        }
    }
    
    /// Fetch incomplete action items across all meetings
    func fetchIncompleteItems() async throws -> [ActionItem] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try ActionItem
                .filter(ActionItem.Columns.isCompleted == false)
                .order(ActionItem.Columns.createdAt.desc)
                .fetchAll(db)
        }
    }
    
    // MARK: - Update
    
    /// Toggle completion status
    func toggleCompletion(id: UUID) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            guard var item = try ActionItem.fetchOne(db, key: id) else { return }
            item.isCompleted.toggle()
            try item.update(db)
        }
    }
    
    /// Update the reminder ID after exporting to Reminders
    func updateReminderID(itemID: UUID, reminderID: String) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            guard var item = try ActionItem.fetchOne(db, key: itemID) else { return }
            item.reminderID = reminderID
            try item.update(db)
        }
    }
    
    /// Update an action item
    func update(_ item: ActionItem) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            try item.update(db)
        }
    }
    
    // MARK: - Delete
    
    /// Delete all action items for a meeting (for re-analysis)
    func deleteItems(for meetingID: UUID) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            _ = try ActionItem
                .filter(ActionItem.Columns.meetingID == meetingID.uuidString)
                .deleteAll(db)
        }
    }
    
    /// Delete a single action item
    func delete(id: UUID) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            _ = try ActionItem.deleteOne(db, key: id)
        }
    }
}
