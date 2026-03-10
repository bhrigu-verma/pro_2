import Foundation

// MARK: - Notification Center Extensions
// App-wide notification names for loosely-coupled communication.

extension Notification.Name {
    // MARK: - Recording
    static let meetingRecordingDidStart = Notification.Name("com.meetingmind.recording.didStart")
    static let meetingRecordingDidStop = Notification.Name("com.meetingmind.recording.didStop")
    static let meetingRecordingDidCancel = Notification.Name("com.meetingmind.recording.didCancel")
    static let meetingRecordingDidFail = Notification.Name("com.meetingmind.recording.didFail")
    
    // MARK: - Transcription
    static let transcriptionSegmentReceived = Notification.Name("com.meetingmind.transcription.segmentReceived")
    static let transcriptionDidComplete = Notification.Name("com.meetingmind.transcription.didComplete")
    static let transcriptionEngineChanged = Notification.Name("com.meetingmind.transcription.engineChanged")
    
    // MARK: - Analysis
    static let analysisDidStart = Notification.Name("com.meetingmind.analysis.didStart")
    static let analysisDidComplete = Notification.Name("com.meetingmind.analysis.didComplete")
    static let analysisDidFail = Notification.Name("com.meetingmind.analysis.didFail")
    
    // MARK: - Audio
    static let audioDeviceDidChange = Notification.Name("com.meetingmind.audio.deviceDidChange")
    static let audioStreamDidDrop = Notification.Name("com.meetingmind.audio.streamDidDrop")
    
    // MARK: - Store
    static let proStatusDidChange = Notification.Name("com.meetingmind.store.proStatusChanged")
    
    // MARK: - Database
    static let meetingDidUpdate = Notification.Name("com.meetingmind.database.meetingUpdated")
    static let meetingDidDelete = Notification.Name("com.meetingmind.database.meetingDeleted")
}

// MARK: - Notification UserInfo Keys

enum NotificationKey {
    static let meetingID = "meetingID"
    static let errorMessage = "errorMessage"
    static let transcriptSegment = "transcriptSegment"
    static let proStatus = "proStatus"
}
