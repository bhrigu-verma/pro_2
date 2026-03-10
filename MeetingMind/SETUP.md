# MeetingMind

**Privacy-first meeting intelligence for macOS.**

Record meetings, transcribe them on-device, and let Claude turn them into structured notes. Audio never leaves your Mac.

---

## 🚀 Setup Guide

### Prerequisites

- **macOS 13.0 Ventura or later** (macOS 14+ recommended)
- **Xcode 15.0+** with Swift 5.9+
- **Apple Developer Account** (for code signing & ScreenCaptureKit entitlements)
- **Claude API Key** from [console.anthropic.com](https://console.anthropic.com/account/keys)

### 1. Clone & Open

```bash
cd /path/to/MeetingMind
open Package.swift
```

Or open the `MeetingMind` directory in Xcode.

### 2. Configure Signing

1. Open the project in Xcode
2. Select the `MeetingMindCore` target
3. Go to **Signing & Capabilities**
4. Select your development team
5. Ensure the bundle identifier is `com.yourname.meetingmind` (or update `BuildConfiguration.swift`)

### 3. Entitlements

The app requires these entitlements (already configured in `MeetingMind.entitlements`):

| Entitlement | Purpose |
|---|---|
| `com.apple.security.app-sandbox` | App Store requirement |
| `com.apple.security.device.audio-input` | Microphone access |
| `com.apple.security.network.client` | Claude API calls |
| `com.apple.security.files.user-selected.read-write` | Export files |
| `com.apple.security.personal-information.calendars` | Calendar matching |
| `com.apple.security.personal-information.addressbook` | Contact matching |

### 4. Permissions

On first launch, MeetingMind will request:

- **Microphone Access** — Required for recording
- **Speech Recognition** — Required for on-device transcription
- **Screen Recording** — Required for system audio capture (Zoom, Meet, etc.)
- **Calendar Access** — Optional, for auto-naming meetings
- **Reminders Access** — Optional, for creating reminders from action items

### 5. Claude API Key

1. Launch MeetingMind
2. Complete the onboarding flow
3. Enter your Claude API key (or add it later in **Settings → Claude API**)
4. The key is stored in your macOS Keychain — never in plain text

### 6. Build & Run

```bash
# Build from command line
swift build

# Or in Xcode: ⌘R
```

---

## 📁 Project Structure

```
MeetingMind/
├── Package.swift
├── MeetingMind.entitlements
├── Info.plist
├── Sources/
│   └── MeetingMindCore/
│       ├── Configuration/
│       │   └── BuildConfiguration.swift     # All constants
│       ├── Utilities/
│       │   ├── Logger.swift                 # os.Logger categories
│       │   ├── CrashHandler.swift           # Crash recovery
│       │   └── MemoryPressureHandler.swift  # Memory monitoring
│       ├── Audio/
│       │   ├── SystemAudioCapture.swift     # ScreenCaptureKit
│       │   ├── MicrophoneCapture.swift      # AVAudioEngine
│       │   ├── AudioMixer.swift             # Mix both streams
│       │   ├── AudioFileWriter.swift        # M4A output
│       │   └── AudioCaptureEngine.swift     # Master coordinator
│       ├── Transcription/
│       │   ├── AppleSpeechTranscriber.swift  # SFSpeechRecognizer
│       │   ├── WhisperTranscriber.swift      # whisper.cpp
│       │   ├── WhisperModelManager.swift     # Model downloads
│       │   └── TranscriptionCoordinator.swift
│       ├── Models/
│       │   ├── MeetingStatus.swift          # State machine
│       │   ├── Meeting.swift                # GRDB Record
│       │   ├── TranscriptSegment.swift      # GRDB Record
│       │   └── ActionItem.swift             # GRDB Record
│       ├── Database/
│       │   ├── DatabaseManager.swift        # SQLite + migrations
│       │   ├── MeetingRepository.swift
│       │   ├── TranscriptRepository.swift
│       │   ├── ActionItemRepository.swift
│       │   └── RecoveryManager.swift
│       ├── Claude/
│       │   ├── AnalysisResult.swift         # Codable types
│       │   ├── PromptBuilder.swift          # All prompts
│       │   ├── ClaudeAPIClient.swift        # HTTP + Keychain
│       │   ├── MeetingAnalyzer.swift        # Orchestrator
│       │   └── MeetingQA.swift              # Q&A engine
│       ├── Integrations/
│       │   ├── CalendarIntegration.swift
│       │   ├── RemindersIntegration.swift
│       │   └── ContactsIntegration.swift
│       ├── StoreKit/
│       │   ├── StoreManager.swift           # StoreKit 2
│       │   └── PaywallView.swift
│       ├── App/
│       │   ├── AppState.swift               # @Observable state
│       │   ├── RecordingCoordinator.swift    # Recording lifecycle
│       │   ├── ExportManager.swift          # MD/TXT/PDF export
│       │   └── NotificationCenter+MeetingMind.swift
│       └── UI/
│           ├── MeetingMindApp.swift          # @main entry
│           ├── MeetingMindView.swift         # Root view
│           ├── MeetingLibraryView.swift      # Sidebar
│           ├── MeetingDetailView.swift       # Detail pane
│           ├── RecordingMiniBar.swift        # Recording overlay
│           ├── QAPanelView.swift             # AI Q&A panel
│           ├── SettingsView.swift            # Preferences
│           └── OnboardingView.swift          # First-run flow
└── Tests/
    └── MeetingMindTests/
        ├── PromptBuilderTests.swift
        ├── MeetingStatusTests.swift
        ├── DatabaseTests.swift
        ├── AnalysisResultTests.swift
        └── BuildConfigurationTests.swift
```

---

## 🏗 Architecture

### Data Flow

```
User → RecordingCoordinator → AudioCaptureEngine → TranscriptionCoordinator
                                    ↓                        ↓
                              AudioFileWriter          AppState (live segments)
                                                            ↓
                                                     MeetingAnalyzer → ClaudeAPIClient
                                                            ↓
                                                      Database (GRDB)
                                                            ↓
                                                        SwiftUI Views
```

### Key Design Decisions

1. **Actor isolation** — All repositories, the database manager, API client, and transcription engines are actors. Thread safety is structural, not manual.

2. **Privacy by architecture** — `ClaudeAPIClient` only accepts `String` parameters. It is structurally impossible to send audio data to the API.

3. **Crash-safe recording** — Transcript segments are saved to SQLite immediately (WAL mode). Audio is written incrementally. `RecoveryManager` detects abandoned recordings on launch.

4. **AsyncStream pipeline** — Audio flows from capture → mixer → transcription as an `AsyncStream<TaggedAudioBuffer>`. Backpressure is handled by the ring buffer.

5. **StoreKit 2** — Modern async API with server-side receipt validation. Trial is tracked by counting completed meetings in the database (not UserDefaults — can't be reset).

---

## 🔒 Privacy

- **Audio recordings** are stored locally in `~/Library/Application Support/MeetingMind/Audio/`
- **Database** (SQLite) is stored in `~/Library/Application Support/MeetingMind/`
- **API key** is stored in macOS Keychain
- **Only text transcripts** are sent to Claude — never audio
- **No telemetry, no analytics, no tracking**

---

## 🧪 Testing

```bash
swift test
```

Tests cover:
- PromptBuilder output validation
- MeetingStatus state machine transitions
- Database model creation and encoding
- AnalysisResult JSON parsing
- BuildConfiguration constants

---

## 📦 Building for Distribution

### Development
```bash
swift build -c debug
```

### Release
```bash
swift build -c release
```

### App Store
Use Xcode Archive workflow:
1. Product → Archive
2. Distribute App → App Store Connect

---

## 🔧 Configuration

Key constants are centralized in `BuildConfiguration.swift`:

| Setting | Default | Description |
|---|---|---|
| `Audio.targetSampleRate` | 16000 Hz | Whisper's native format |
| `Audio.tapBufferSize` | 4096 | AVAudioEngine buffer size |
| `Whisper.chunkDurationSeconds` | 30 | Processing chunk size |
| `Claude.maxTranscriptWordsPerChunk` | 30000 | Chunking threshold |
| `Trial.freeMeetingLimit` | 5 | Free tier meeting count |

---

## License

Proprietary. All rights reserved.
