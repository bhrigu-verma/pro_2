import Foundation
import os

// MARK: - CrashHandler
// Sets up crash signal handlers and logs last state for recovery.
// On launch, checks if previous run crashed and offers recovery.

final class CrashHandler {
    
    static let shared = CrashHandler()
    
    private let crashFlagKey = "com.meetingmind.lastCrashTimestamp"
    private let lastStateKey = "com.meetingmind.lastRecordingState"
    
    private init() {}
    
    // MARK: - Setup
    
    func install() {
        // Save state periodically so we can recover
        // Note: Signal handlers are limited in what they can do safely.
        // We rely on UserDefaults state flags instead.
        
        // Set up exception handler
        NSSetUncaughtExceptionHandler { exception in
            let timestamp = Date().timeIntervalSince1970
            UserDefaults.standard.set(timestamp, forKey: "com.meetingmind.lastCrashTimestamp")
            UserDefaults.standard.set(exception.reason ?? "Unknown", forKey: "com.meetingmind.lastCrashReason")
            UserDefaults.standard.synchronize()
            
            Log.audio.fault("Uncaught exception: \(exception.name.rawValue) — \(exception.reason ?? "no reason")")
        }
        
        Log.audio.info("CrashHandler installed")
    }
    
    // MARK: - State Tracking
    
    /// Called when recording starts — marks that we're in a recording state
    func markRecordingStarted(meetingID: UUID) {
        UserDefaults.standard.set(meetingID.uuidString, forKey: lastStateKey)
        UserDefaults.standard.synchronize()
    }
    
    /// Called when recording stops normally
    func markRecordingStopped() {
        UserDefaults.standard.removeObject(forKey: lastStateKey)
        UserDefaults.standard.synchronize()
    }
    
    // MARK: - Crash Detection
    
    /// Returns true if the previous session crashed during a recording
    var didCrashDuringRecording: Bool {
        return UserDefaults.standard.string(forKey: lastStateKey) != nil
    }
    
    /// Returns the meeting ID that was being recorded when the crash happened
    var crashedMeetingID: UUID? {
        guard let idString = UserDefaults.standard.string(forKey: lastStateKey) else { return nil }
        return UUID(uuidString: idString)
    }
    
    /// Returns the crash timestamp if available
    var lastCrashTimestamp: Date? {
        let ts = UserDefaults.standard.double(forKey: crashFlagKey)
        guard ts > 0 else { return nil }
        return Date(timeIntervalSince1970: ts)
    }
    
    /// Returns the crash reason if available
    var lastCrashReason: String? {
        return UserDefaults.standard.string(forKey: "com.meetingmind.lastCrashReason")
    }
    
    /// Clear crash state after recovery is handled
    func clearCrashState() {
        UserDefaults.standard.removeObject(forKey: crashFlagKey)
        UserDefaults.standard.removeObject(forKey: lastStateKey)
        UserDefaults.standard.removeObject(forKey: "com.meetingmind.lastCrashReason")
    }
}
