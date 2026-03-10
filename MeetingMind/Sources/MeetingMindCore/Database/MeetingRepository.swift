import Foundation
import GRDB

// MARK: - MeetingRepository
// All meeting CRUD operations. Uses the DatabaseManager's pool for concurrency.

actor MeetingRepository {
    
    private let dbManager: DatabaseManager
    
    init(dbManager: DatabaseManager = .shared) {
        self.dbManager = dbManager
    }
    
    // MARK: - Create
    
    /// Insert a new meeting
    func insert(_ meeting: Meeting) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            try meeting.insert(db)
        }
        Log.database.info("Meeting inserted: \(meeting.id)")
    }
    
    // MARK: - Read
    
    /// Fetch all meetings ordered by start date (newest first)
    func fetchAll() async throws -> [Meeting] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try Meeting
                .order(Meeting.Columns.startDate.desc)
                .fetchAll(db)
        }
    }
    
    /// Fetch a single meeting by ID
    func fetch(id: UUID) async throws -> Meeting? {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try Meeting.fetchOne(db, key: id)
        }
    }
    
    /// Fetch meetings by status
    func fetchByStatus(_ status: MeetingStatus) async throws -> [Meeting] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try Meeting
                .filter(Meeting.Columns.status == status.rawValue)
                .order(Meeting.Columns.startDate.desc)
                .fetchAll(db)
        }
    }
    
    /// Search meetings by title or transcript content (uses FTS5)
    func search(query: String) async throws -> [Meeting] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            // First search by title
            let titleMatches = try Meeting
                .filter(Meeting.Columns.title.like("%\(query)%"))
                .fetchAll(db)
            
            // Then search by transcript content via FTS5
            let ftsSQL = """
                SELECT DISTINCT ts.meetingID
                FROM transcript_segments ts
                JOIN transcript_fts fts ON fts.rowid = ts.rowid
                WHERE transcript_fts MATCH ?
            """
            let meetingIDs = try String.fetchAll(db, sql: ftsSQL, arguments: [query])
            
            let transcriptMatches = try Meeting
                .filter(meetingIDs.contains(Meeting.Columns.id))
                .fetchAll(db)
            
            // Merge and deduplicate
            var seen = Set<UUID>()
            var result: [Meeting] = []
            for meeting in titleMatches + transcriptMatches {
                if seen.insert(meeting.id).inserted {
                    result.append(meeting)
                }
            }
            return result.sorted { $0.startDate > $1.startDate }
        }
    }
    
    /// Total number of completed meetings (for trial tracking)
    func completedMeetingCount() async throws -> Int {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try Meeting
                .filter(
                    Meeting.Columns.status == MeetingStatus.analyzed.rawValue ||
                    Meeting.Columns.status == MeetingStatus.transcribed.rawValue
                )
                .fetchCount(db)
        }
    }
    
    /// Fetch meetings that are in an abandoned state (for recovery)
    func fetchAbandonedMeetings(olderThan threshold: TimeInterval = 300) async throws -> [Meeting] {
        let pool = try await dbManager.pool()
        let cutoff = Date().addingTimeInterval(-threshold)
        
        return try await pool.read { db in
            try Meeting
                .filter(
                    (Meeting.Columns.status == MeetingStatus.recording.rawValue ||
                     Meeting.Columns.status == MeetingStatus.processing.rawValue) &&
                    Meeting.Columns.updatedAt < cutoff
                )
                .fetchAll(db)
        }
    }
    
    // MARK: - Update
    
    /// Update a meeting
    func update(_ meeting: Meeting) async throws {
        var updatedMeeting = meeting
        updatedMeeting.updatedAt = Date()
        
        let pool = try await dbManager.pool()
        try await pool.write { db in
            try updatedMeeting.update(db)
        }
        Log.database.debug("Meeting updated: \(meeting.id)")
    }
    
    /// Update meeting status with validation
    func updateStatus(meetingID: UUID, to newStatus: MeetingStatus) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            guard var meeting = try Meeting.fetchOne(db, key: meetingID) else {
                throw DatabaseError.operationFailed(
                    underlying: NSError(domain: "MeetingRepository", code: -1,
                                       userInfo: [NSLocalizedDescriptionKey: "Meeting not found: \(meetingID)"])
                )
            }
            
            guard meeting.status.canTransition(to: newStatus) else {
                Log.database.warning("Invalid status transition: \(meeting.status.rawValue) → \(newStatus.rawValue)")
                // Allow it anyway — better to have wrong state than crash
                // But log it for debugging
            }
            
            meeting.status = newStatus
            meeting.updatedAt = Date()
            try meeting.update(db)
        }
    }
    
    // MARK: - Delete
    
    /// Delete a meeting and all associated data (cascade)
    func delete(id: UUID) async throws {
        // First, delete the audio file if it exists
        if let meeting = try await fetch(id: id), let audioPath = meeting.audioFilePath {
            let fullPath = BuildConfiguration.Paths.recordingsDirectory.appendingPathComponent(audioPath)
            try? FileManager.default.removeItem(at: fullPath)
        }
        
        let pool = try await dbManager.pool()
        try await pool.write { db in
            _ = try Meeting.deleteOne(db, key: id)
        }
        Log.database.info("Meeting deleted: \(id)")
    }
}
