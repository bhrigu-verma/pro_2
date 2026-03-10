import SwiftUI
import AVFoundation
import Speech

// MARK: - SettingsView
// Settings window with tabs: General, Transcription, Claude API, Privacy, About.

struct SettingsView: View {
    
    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gear") }
            
            TranscriptionSettingsTab()
                .tabItem { Label("Transcription", systemImage: "waveform") }
            
            ClaudeSettingsTab()
                .tabItem { Label("Claude API", systemImage: "brain") }
            
            PrivacySettingsTab()
                .tabItem { Label("Privacy", systemImage: "lock.shield") }
            
            AboutSettingsTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 400)
    }
}

// MARK: - General Settings

struct GeneralSettingsTab: View {
    @AppStorage(BuildConfiguration.UserDefaultsKey.saveAudioRecording)
    private var saveAudio = true
    
    @AppStorage(BuildConfiguration.UserDefaultsKey.autoAnalyzeOnStop)
    private var autoAnalyze = false
    
    @AppStorage(BuildConfiguration.UserDefaultsKey.calendarIntegrationEnabled)
    private var calendarEnabled = true
    
    var body: some View {
        Form {
            Section("Recording") {
                Toggle("Save audio recordings", isOn: $saveAudio)
                Text("Audio files are stored locally and never uploaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Section("Analysis") {
                Toggle("Automatically analyze after recording", isOn: $autoAnalyze)
                Text("Uses Claude API. Requires API key and active subscription.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Section("Calendar") {
                Toggle("Match recordings with calendar events", isOn: $calendarEnabled)
                Text("Automatically names meetings based on your calendar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Transcription Settings

struct TranscriptionSettingsTab: View {
    @AppStorage(BuildConfiguration.UserDefaultsKey.preferredTranscriptionEngine)
    private var engine = "Apple Speech"
    
    @State private var speechPermission: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    @State private var micPermission: AVAuthorizationStatus = .notDetermined
    
    var body: some View {
        Form {
            Section("Engine") {
                Picker("Transcription Engine", selection: $engine) {
                    Text("Apple Speech (Live)").tag("Apple Speech")
                    Text("Whisper (High Accuracy)").tag("Whisper")
                }
                .pickerStyle(.radioGroup)
                
                if engine == "Whisper" {
                    Text("Whisper provides higher accuracy but processes after recording stops. Requires Pro subscription.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Apple Speech provides live transcription during recording. Always on-device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            
            Section("Permissions") {
                permissionRow(
                    title: "Microphone",
                    status: micPermissionText,
                    isGranted: micPermission == .authorized,
                    action: requestMicPermission
                )
                
                permissionRow(
                    title: "Speech Recognition",
                    status: speechPermissionText,
                    isGranted: speechPermission == .authorized,
                    action: requestSpeechPermission
                )
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            checkPermissions()
        }
    }
    
    private var micPermissionText: String {
        switch micPermission {
        case .authorized: return "Granted"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not Asked"
        @unknown default: return "Unknown"
        }
    }
    
    private var speechPermissionText: String {
        switch speechPermission {
        case .authorized: return "Granted"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not Asked"
        @unknown default: return "Unknown"
        }
    }
    
    private func permissionRow(title: String, status: String, isGranted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(isGranted ? .green : .orange)
            
            Text(title)
            
            Spacer()
            
            Text(status)
                .foregroundStyle(.secondary)
            
            if !isGranted {
                Button("Request") { action() }
                    .controlSize(.small)
            }
        }
    }
    
    private func checkPermissions() {
        micPermission = AVCaptureDevice.authorizationStatus(for: .audio)
        speechPermission = SFSpeechRecognizer.authorizationStatus()
    }
    
    private func requestMicPermission() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in checkPermissions() }
        }
    }
    
    private func requestSpeechPermission() {
        SFSpeechRecognizer.requestAuthorization { _ in
            Task { @MainActor in checkPermissions() }
        }
    }
}

// MARK: - Claude Settings

struct ClaudeSettingsTab: View {
    @State private var apiKey = ""
    @State private var hasKey = false
    @State private var isValidating = false
    @State private var validationResult: String?
    
    var body: some View {
        Form {
            Section("API Key") {
                if hasKey {
                    HStack {
                        Text("API Key")
                        Spacer()
                        Text("••••••••" + (apiKey.suffix(4)))
                            .foregroundStyle(.secondary)
                        
                        Button("Remove") {
                            ClaudeAPIClient.deleteAPIKey()
                            hasKey = false
                            apiKey = ""
                        }
                        .controlSize(.small)
                    }
                } else {
                    SecureField("Enter your Claude API key", text: $apiKey)
                    
                    Button("Save API Key") {
                        try? ClaudeAPIClient.saveAPIKey(apiKey)
                        hasKey = true
                    }
                    .disabled(apiKey.isEmpty)
                }
                
                Text("Your API key is stored securely in your Mac's Keychain. It is never sent anywhere except to Anthropic's API.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Section("Get an API Key") {
                Link("Get your API key from console.anthropic.com", destination: URL(string: "https://console.anthropic.com/account/keys")!)
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .padding()
        .task {
            if let key = ClaudeAPIClient.getAPIKey() {
                apiKey = key
                hasKey = true
            }
        }
    }
}

// MARK: - Privacy Settings

struct PrivacySettingsTab: View {
    @State private var audioFileSize = "Calculating..."
    @State private var dbSize = "Calculating..."
    
    var body: some View {
        Form {
            Section("Data Storage") {
                HStack {
                    Text("Audio recordings")
                    Spacer()
                    Text(audioFileSize)
                        .foregroundStyle(.secondary)
                }
                
                HStack {
                    Text("Database")
                    Spacer()
                    Text(dbSize)
                        .foregroundStyle(.secondary)
                }
                
                Button("Open Data Folder in Finder") {
                    NSWorkspace.shared.open(BuildConfiguration.FilePath.appSupportDirectory)
                }
                .controlSize(.small)
            }
            
            Section("Privacy") {
                VStack(alignment: .leading, spacing: 8) {
                    privacyPoint(icon: "waveform.slash", text: "Audio recordings never leave your Mac")
                    privacyPoint(icon: "text.bubble", text: "Only text transcripts are sent to Claude (when you request analysis)")
                    privacyPoint(icon: "lock.shield", text: "API key stored in macOS Keychain")
                    privacyPoint(icon: "internaldrive", text: "All data stored locally in Application Support")
                    privacyPoint(icon: "trash", text: "Delete all data anytime from this settings page")
                }
            }
            
            Section("Danger Zone") {
                Button("Delete All Recordings and Data", role: .destructive) {
                    // TODO: Implement with confirmation dialog
                }
                .foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .padding()
        .task {
            calculateSizes()
        }
    }
    
    private func privacyPoint(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.green)
                .frame(width: 20)
            Text(text)
                .font(.callout)
        }
    }
    
    private func calculateSizes() {
        let fm = FileManager.default
        
        // Audio files
        let audioDir = BuildConfiguration.FilePath.audioDirectory
        if let enumerator = fm.enumerator(at: audioDir, includingPropertiesForKeys: [.fileSizeKey]) {
            var totalSize: Int64 = 0
            while let url = enumerator.nextObject() as? URL {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey])
                totalSize += Int64(values?.fileSize ?? 0)
            }
            audioFileSize = ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
        } else {
            audioFileSize = "0 bytes"
        }
        
        // Database
        let dbPath = BuildConfiguration.FilePath.appSupportDirectory
            .appendingPathComponent("MeetingMind.sqlite")
        if let attrs = try? fm.attributesOfItem(atPath: dbPath.path),
           let size = attrs[.size] as? Int64 {
            dbSize = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        } else {
            dbSize = "0 bytes"
        }
    }
}

// MARK: - About Settings

struct AboutSettingsTab: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.blue.gradient)
            
            Text("MeetingMind")
                .font(.largeTitle.bold())
            
            Text("Version \(BuildConfiguration.appVersion) (\(BuildConfiguration.buildNumber))")
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Text("Record meetings, transcribe them on-device, and let Claude turn them into structured notes.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            
            Divider()
            
            VStack(spacing: 4) {
                Text("Privacy-first meeting intelligence for macOS")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                
                Text("© 2024 MeetingMind. All rights reserved.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
