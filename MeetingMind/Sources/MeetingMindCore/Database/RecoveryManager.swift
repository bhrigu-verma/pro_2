import Foundation

// MARK: - RecoveryManager
// Handles incomplete recordings from crashes or force-quits.
// On launch, checks for meetings stuck in 'recording' or 'processing' state.

actor RecoveryManager {
    
    private let meetingRepo: MeetingRepository
    private let transcriptRepo: TranscriptRepository
    
    init(meetingRepo: MeetingRepository = MeetingRepository(),
         transcriptRepo: TranscriptRepository = TranscriptRepository()) {
        self.meetingRepo = meetingRepo
        self.transcriptRepo = transcriptRepo
    }
    
    /// Check for abandoned recordings on app launch
    /// Returns meetings that need recovery attention
    func checkForAbandonedRecordings() async throws -> [Meeting] {
        // Meetings in recording/processing state that haven't been updated in 5+ minutes
        let abandoned = try await meetingRepo.fetchAbandonedMeetings(olderThan: 300)
        
        if !abandoned.isEmpty {
            Log.database.warning("Found \(abandoned.count) abandoned recording(s)")
        }
        
        return abandoned
    }
    
    /// Attempt to recover an abandoned meeting
    /// Marks it as failed with a recovery note, preserving any partial transcript
    func recoverMeeting(_ meeting: Meeting) async throws {
        var recovered = meeting
        recovered.status = .failed
        recovered.endDate = recovered.updatedAt // Best guess at when it stopped
        recovered.errorMessage = "Recording was interrupted (app crash or force-quit). Partial transcript may be available."
        
        // Count how many segments we have
        let segments = try await transcriptRepo.fetchSegments(for: meeting.id)
        
        if !segments.isEmpty {
            // We have some transcript — calculate word count
            recovered.wordCount = segments.reduce(0) { $0 + $1.text.split(separator: " ").count }
            recovered.status = .transcribed // It has usable content
            
            Log.database.info("Recovered meeting \(meeting.id) with \(segments.count) transcript segments")
        } else {
            Log.database.info("Recovered meeting \(meeting.id) — no transcript segments found")
        }
        
        try await meetingRepo.update(recovered)
    }
    
    /// Delete an abandoned meeting that can't be recovered
    func deleteAbandonedMeeting(_ meeting: Meeting) async throws {
        try await meetingRepo.delete(id: meeting.id)
        Log.database.info("Deleted abandoned meeting: \(meeting.id)")
    }
    
    /// Recover all abandoned meetings automatically
    func recoverAll() async throws {
        let abandoned = try await checkForAbandonedRecordings()
        for meeting in abandoned {
            try await recoverMeeting(meeting)
        }
    }
}
