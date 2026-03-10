import Foundation
import AVFoundation

// MARK: - Build Configuration
// Central location for all app constants. No magic strings elsewhere.

enum BuildConfiguration {
    
    // MARK: - App Identity
    static let bundleIdentifier = "com.yourname.meetingmind"
    static let appName = "MeetingMind"
    static let appVersion = "1.0.0"
    static let buildNumber = "1"
    static let minimumOS = "13.0"
    
    // MARK: - StoreKit Product IDs
    enum ProductID {
        static let monthlySubscription = "com.yourname.meetingmind.pro.monthly"
        static let yearlySubscription = "com.yourname.meetingmind.pro.yearly"
        static let lifetimePurchase = "com.yourname.meetingmind.pro.lifetime"
        
        // Convenience aliases used in UI
        static let proMonthly = monthlySubscription
        static let proYearly = yearlySubscription
        static let proLifetime = lifetimePurchase
        
        static var allProducts: [String] {
            [monthlySubscription, yearlySubscription, lifetimePurchase]
        }
    }
    
    // MARK: - Trial Configuration
    enum Trial {
        /// Number of free meetings before paywall
        static let freeMeetingLimit = 5
    }
    
    // MARK: - Claude API
    enum Claude {
        static let apiBaseURL = "https://api.anthropic.com/v1"
        static let analysisModel = "claude-sonnet-4-6"
        static let qaModel = "claude-haiku-4-5-20251001"
        static let apiVersion = "2023-06-01"
        
        // Convenience aliases
        static let sonnetModel = analysisModel
        static let haikuModel = qaModel
        static let maxTokens = 4096
        /// Maximum words before chunking a transcript for analysis
        static let maxTranscriptWordsPerChunk = 30_000
        /// Maximum Q&A conversation turns to keep in context
        static let maxQATurns = 10
        /// Retry attempts for server errors (5xx)
        static let maxRetries = 3
        /// Delay between retries (seconds)
        static let retryBaseDelay: TimeInterval = 2.0
    }
    
    // MARK: - Audio Pipeline
    enum Audio {
        /// Target sample rate for transcription (Whisper native format)
        static let targetSampleRate: Double = 16_000
        /// Target channels (mono)
        static let targetChannels: UInt32 = 1
        /// Alias for targetChannels
        static let channelCount: UInt32 = 1
        /// Audio buffer size for AVAudioEngine tap
        static let tapBufferSize: AVAudioFrameCount = 4096
        /// Ring buffer capacity in seconds (prevents frame drops)
        static let ringBufferCapacitySeconds: Double = 30.0
        /// Live transcription chunk interval in seconds
        static let liveTranscriptionInterval: TimeInterval = 3.0
    }
    
    // MARK: - Whisper
    enum Whisper {
        /// Chunk size in seconds for whisper processing
        static let chunkDurationSeconds: Double = 30.0
        /// Overlap in seconds between chunks to prevent word loss at boundaries
        static let chunkOverlapSeconds: Double = 5.0
        /// Bundled model name
        static let bundledModelName = "ggml-tiny.en"
        /// Downloadable model definitions
        static let downloadableModels: [(name: String, size: String, url: String)] = [
            ("ggml-base.en", "140 MB", "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin"),
            ("ggml-small.en", "460 MB", "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin"),
        ]
    }
    
    // MARK: - File Paths
    enum Paths {
        static let appSupportDirectoryName = "MeetingMind"
        static let recordingsDirectoryName = "Recordings"
        static let modelsDirectoryName = "Models"
        static let databaseFileName = "meetingmind.sqlite"
        static let crashLogFileName = "crash.log"
        
        static var appSupportDirectory: URL {
            let fm = FileManager.default
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            return appSupport.appendingPathComponent(appSupportDirectoryName)
        }
        
        static var recordingsDirectory: URL {
            appSupportDirectory.appendingPathComponent(recordingsDirectoryName)
        }
        
        static var modelsDirectory: URL {
            appSupportDirectory.appendingPathComponent(modelsDirectoryName)
        }
        
        static var databaseURL: URL {
            appSupportDirectory.appendingPathComponent(databaseFileName)
        }
        
        static var crashLogURL: URL {
            appSupportDirectory.appendingPathComponent(crashLogFileName)
        }
        
        /// Ensures all required directories exist. Call on app launch.
        static func ensureDirectoriesExist() throws {
            let fm = FileManager.default
            let dirs = [appSupportDirectory, recordingsDirectory, modelsDirectory]
            for dir in dirs {
                if !fm.fileExists(atPath: dir.path) {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                }
            }
        }
    }
    
    // MARK: - Logging
    enum Logging {
        static let subsystem = "com.yourname.meetingmind"
        
        enum Category: String {
            case audio = "audio"
            case transcription = "transcription"
            case claude = "claude"
            case database = "database"
            case ui = "ui"
            case export = "export"
            case storekit = "storekit"
            case permissions = "permissions"
        }
    }
    
    // MARK: - Keychain
    enum Keychain {
        static let serviceName = "com.yourname.meetingmind"
        static let claudeAPIKeyAccount = "claude-api-key"
    }
    
    // MARK: - UserDefaults Keys
    enum UserDefaultsKey {
        static let onboardingCompleted = "onboarding_completed"
        static let autoAnalyzeOnStop = "auto_analyze_on_stop"
        static let saveAudioRecording = "save_audio_recording"
        static let preferredTranscriptionEngine = "preferred_transcription_engine"
        static let selectedWhisperModel = "selected_whisper_model"
        static let selectedMicrophoneDeviceID = "selected_microphone_device_id"
        static let calendarIntegrationEnabled = "calendar_integration_enabled"
        static let selectedCalendarIdentifiers = "selected_calendar_identifiers"
        static let selectedRemindersListIdentifier = "selected_reminders_list_identifier"
        static let launchAtLogin = "launch_at_login"
        static let trialMeetingCount = "trial_meeting_count"
    }
    
    // MARK: - Path Aliases (backward compatibility)
    typealias FilePath = Paths
}
