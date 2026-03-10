import Foundation
import GRDB

// MARK: - TranscriptRepository
// Handles storage and retrieval of transcript segments.
// Designed for high-frequency inserts during live recording.

actor TranscriptRepository {
    
    private let dbManager: DatabaseManager
    
    init(dbManager: DatabaseManager = .shared) {
        self.dbManager = dbManager
    }
    
    // MARK: - Create
    
    /// Insert a single transcript segment
    func insert(_ segment: TranscriptSegment) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            try segment.insert(db)
            
            // Update FTS index
            try db.execute(
                sql: "INSERT INTO transcript_fts(rowid, text) VALUES (last_insert_rowid(), ?)",
                arguments: [segment.text]
            )
        }
    }
    
    /// Batch insert multiple segments (for Whisper results)
    func insertBatch(_ segments: [TranscriptSegment]) async throws {
        guard !segments.isEmpty else { return }
        
        let pool = try await dbManager.pool()
        try await pool.write { db in
            for segment in segments {
                try segment.insert(db)
            }
            
            // Batch update FTS
            for segment in segments {
                try db.execute(
                    sql: "INSERT INTO transcript_fts(text) VALUES (?)",
                    arguments: [segment.text]
                )
            }
        }
        
        Log.database.info("Batch inserted \(segments.count) transcript segments")
    }
    
    // MARK: - Read
    
    /// Fetch all segments for a meeting, ordered by sequence
    func fetchSegments(for meetingID: UUID) async throws -> [TranscriptSegment] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try TranscriptSegment
                .filter(TranscriptSegment.Columns.meetingID == meetingID.uuidString)
                .order(TranscriptSegment.Columns.sequenceIndex.asc)
                .fetchAll(db)
        }
    }
    
    /// Fetch only final segments (exclude partial results)
    func fetchFinalSegments(for meetingID: UUID) async throws -> [TranscriptSegment] {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            try TranscriptSegment
                .filter(
                    TranscriptSegment.Columns.meetingID == meetingID.uuidString &&
                    TranscriptSegment.Columns.isFinal == true
                )
                .order(TranscriptSegment.Columns.sequenceIndex.asc)
                .fetchAll(db)
        }
    }
    
    /// Get the full transcript as a single string
    func fullTranscriptText(for meetingID: UUID) async throws -> String {
        let segments = try await fetchFinalSegments(for: meetingID)
        return segments.map { "[\($0.formattedTimestamp)] [\($0.speaker)]: \($0.text)" }
            .joined(separator: "\n")
    }
    
    /// Get the next sequence index for a meeting
    func nextSequenceIndex(for meetingID: UUID) async throws -> Int {
        let pool = try await dbManager.pool()
        return try await pool.read { db in
            let count = try TranscriptSegment
                .filter(TranscriptSegment.Columns.meetingID == meetingID.uuidString)
                .fetchCount(db)
            return count
        }
    }
    
    /// Total word count for a meeting's transcript
    func wordCount(for meetingID: UUID) async throws -> Int {
        let segments = try await fetchFinalSegments(for: meetingID)
        return segments.reduce(0) { count, segment in
            count + segment.text.split(separator: " ").count
        }
    }
    
    // MARK: - Update
    
    /// Replace partial segment with final version
    func updateSegment(_ segment: TranscriptSegment) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            try segment.update(db)
        }
    }
    
    // MARK: - Delete
    
    /// Delete all segments for a meeting (used when re-transcribing with Whisper)
    func deleteSegments(for meetingID: UUID) async throws {
        let pool = try await dbManager.pool()
        try await pool.write { db in
            _ = try TranscriptSegment
                .filter(TranscriptSegment.Columns.meetingID == meetingID.uuidString)
                .deleteAll(db)
        }
        Log.database.info("Deleted all transcript segments for meeting \(meetingID)")
    }
}
