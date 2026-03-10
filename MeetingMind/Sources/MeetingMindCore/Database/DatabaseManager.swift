import Foundation
import GRDB

// MARK: - DatabaseManager
// Sets up and manages the GRDB database pool with migrations, WAL mode, and FTS5.
//
// Key design decisions:
// - DatabasePool for concurrent reads during recording (UI reads while audio writes)
// - WAL mode for non-blocking reads
// - FTS5 virtual table on transcript content for fast search
// - Incremental migrations for future schema changes
// - Actor-isolated for thread safety

/// Database errors
enum DatabaseError: LocalizedError {
    case setupFailed(underlying: Error)
    case migrationFailed(underlying: Error)
    case operationFailed(underlying: Error)
    
    var errorDescription: String? {
        switch self {
        case .setupFailed(let error):
            return "Database setup failed: \(error.localizedDescription)"
        case .migrationFailed(let error):
            return "Database migration failed: \(error.localizedDescription)"
        case .operationFailed(let error):
            return "Database operation failed: \(error.localizedDescription)"
        }
    }
}

/// Manages the SQLite database
actor DatabaseManager {
    
    // MARK: - Singleton
    
    static let shared = DatabaseManager()
    
    // MARK: - Properties
    
    /// The database pool for concurrent access
    private(set) var dbPool: DatabasePool?
    
    /// Whether the database is set up and ready
    private(set) var isReady = false
    
    // MARK: - Setup
    
    /// Initialize the database — must be called before any database operations
    func initialize() throws {
        try setup()
    }
    
    /// Setup the database (called by initialize)
    func setup() throws {
        guard !isReady else { return }
        
        // Ensure directories exist
        try BuildConfiguration.Paths.ensureDirectoriesExist()
        
        let dbURL = BuildConfiguration.Paths.databaseURL
        
        do {
            // Create database pool with WAL mode for concurrent reads
            var config = Configuration()
            config.prepareDatabase { db in
                // Enable WAL mode
                try db.execute(sql: "PRAGMA journal_mode = WAL")
                // Enable foreign keys
                try db.execute(sql: "PRAGMA foreign_keys = ON")
            }
            
            let pool = try DatabasePool(path: dbURL.path, configuration: config)
            
            // Run migrations
            try runMigrations(on: pool)
            
            self.dbPool = pool
            self.isReady = true
            
            Log.database.info("Database initialized at \(dbURL.path)")
            
        } catch {
            Log.database.error("Database setup failed: \(error.localizedDescription)")
            throw DatabaseError.setupFailed(underlying: error)
        }
    }
    
    /// Get the database pool (throws if not set up)
    func pool() throws -> DatabasePool {
        guard let pool = dbPool else {
            throw DatabaseError.setupFailed(
                underlying: NSError(domain: "DatabaseManager", code: -1,
                                   userInfo: [NSLocalizedDescriptionKey: "Database not initialized. Call setup() first."])
            )
        }
        return pool
    }
    
    // MARK: - Migrations
    
    private func runMigrations(on pool: DatabasePool) throws {
        var migrator = DatabaseMigrator()
        
        // In DEBUG, always re-check migrations; in RELEASE, skip if up-to-date
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = false
        #endif
        
        // Migration 1: Initial schema
        migrator.registerMigration("v1_initial") { db in
            
            // Meetings table
            try db.create(table: "meetings") { t in
                t.column("id", .text).primaryKey()
                t.column("title", .text).notNull().defaults(to: "Untitled Meeting")
                t.column("startDate", .datetime).notNull()
                t.column("endDate", .datetime)
                t.column("status", .text).notNull().defaults(to: MeetingStatus.recording.rawValue)
                t.column("audioFilePath", .text)
                t.column("summary", .text)
                t.column("decisionsJSON", .text)
                t.column("topicsJSON", .text)
                t.column("sentiment", .text)
                t.column("sentimentReason", .text)
                t.column("calendarEventID", .text)
                t.column("wordCount", .integer).notNull().defaults(to: 0)
                t.column("transcriptionEngine", .text)
                t.column("errorMessage", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            
            // Index on startDate for chronological listing
            try db.create(index: "idx_meetings_startDate", on: "meetings", columns: ["startDate"])
            // Index on status for recovery manager queries
            try db.create(index: "idx_meetings_status", on: "meetings", columns: ["status"])
            
            // Transcript segments table
            try db.create(table: "transcript_segments") { t in
                t.column("id", .text).primaryKey()
                t.column("meetingID", .text).notNull()
                    .references("meetings", onDelete: .cascade)
                t.column("text", .text).notNull()
                t.column("startTime", .double).notNull()
                t.column("endTime", .double).notNull()
                t.column("speaker", .text).notNull()
                t.column("isFinal", .boolean).notNull().defaults(to: true)
                t.column("engine", .text).notNull()
                t.column("confidence", .double).notNull().defaults(to: 0)
                t.column("sequenceIndex", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            
            // Index for fetching segments by meeting
            try db.create(index: "idx_segments_meetingID", on: "transcript_segments", columns: ["meetingID"])
            // Index for ordering within a meeting
            try db.create(index: "idx_segments_sequence", on: "transcript_segments", columns: ["meetingID", "sequenceIndex"])
            
            // Action items table
            try db.create(table: "action_items") { t in
                t.column("id", .text).primaryKey()
                t.column("meetingID", .text).notNull()
                    .references("meetings", onDelete: .cascade)
                t.column("task", .text).notNull()
                t.column("owner", .text)
                t.column("deadline", .text)
                t.column("isCompleted", .boolean).notNull().defaults(to: false)
                t.column("reminderID", .text)
                t.column("sortOrder", .integer).notNull().defaults(to: 0)
                t.column("createdAt", .datetime).notNull()
            }
            
            // Index for fetching action items by meeting
            try db.create(index: "idx_actions_meetingID", on: "action_items", columns: ["meetingID"])
            
            // FTS5 virtual table for full-text search on transcript content
            try db.create(virtualTable: "transcript_fts", using: FTS5()) { t in
                t.column("text")
                t.tokenizer = .porter(wrapping: .unicode61())
            }
        }
        
        do {
            try migrator.migrate(pool)
            Log.database.info("Database migrations completed")
        } catch {
            Log.database.error("Database migration failed: \(error.localizedDescription)")
            throw DatabaseError.migrationFailed(underlying: error)
        }
    }
}
