import SwiftUI
import AVFoundation
import Speech

// MARK: - OnboardingView
// Three-step onboarding: Welcome → Permissions → API Key (optional).
// Beautiful, concise. Privacy is the opening pitch.

struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @EnvironmentObject var storeManager: StoreManager
    
    @State private var currentStep = 0
    
    var body: some View {
        VStack(spacing: 0) {
            // Progress indicator
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { step in
                    Circle()
                        .fill(step <= currentStep ? .blue : .secondary.opacity(0.3))
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.top, 20)
            
            // Content
            TabView(selection: $currentStep) {
                WelcomeStep(onNext: { currentStep = 1 })
                    .tag(0)
                
                PermissionsStep(onNext: { currentStep = 2 })
                    .tag(1)
                
                APIKeyStep(onFinish: finishOnboarding)
                    .tag(2)
            }
            .tabViewStyle(.automatic)
        }
        .frame(width: 520, height: 480)
        .background(.regularMaterial)
        .interactiveDismissDisabled()
    }
    
    private func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: BuildConfiguration.UserDefaultsKey.onboardingCompleted)
        dismiss()
    }
}

// MARK: - Welcome Step

struct WelcomeStep: View {
    let onNext: () -> Void
    
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.blue.gradient)
            
            Text("Welcome to MeetingMind")
                .font(.largeTitle.bold())
            
            Text("Record your meetings, get AI-powered notes.\nEverything stays on your Mac.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            
            VStack(alignment: .leading, spacing: 12) {
                featurePoint(icon: "mic.fill", title: "Record", description: "Capture system audio and microphone")
                featurePoint(icon: "text.alignleft", title: "Transcribe", description: "On-device speech recognition")
                featurePoint(icon: "sparkles", title: "Analyze", description: "AI-powered summaries and action items")
                featurePoint(icon: "lock.shield.fill", title: "Private", description: "Audio never leaves your Mac")
            }
            .padding(.horizontal, 40)
            
            Spacer()
            
            Button(action: onNext) {
                Text("Get Started")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 60)
            .padding(.bottom, 30)
        }
    }
    
    private func featurePoint(icon: String, title: String, description: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.blue)
                .frame(width: 30)
            
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Permissions Step

struct PermissionsStep: View {
    let onNext: () -> Void
    
    @State private var micGranted = false
    @State private var speechGranted = false
    @State private var screenGranted = false
    
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            
            Image(systemName: "shield.checkered")
                .font(.system(size: 48))
                .foregroundStyle(.green)
            
            Text("Permissions Needed")
                .font(.title.bold())
            
            Text("MeetingMind needs access to record audio.\nAll processing happens locally on your Mac.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            
            VStack(spacing: 12) {
                permissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    description: "To record your voice",
                    isGranted: micGranted,
                    action: requestMic
                )
                
                permissionRow(
                    icon: "waveform",
                    title: "Speech Recognition",
                    description: "For on-device transcription",
                    isGranted: speechGranted,
                    action: requestSpeech
                )
                
                permissionRow(
                    icon: "rectangle.on.rectangle",
                    title: "Screen Recording",
                    description: "To capture system audio (Zoom, Meet, etc.)",
                    isGranted: screenGranted,
                    action: requestScreen
                )
            }
            .padding(.horizontal, 40)
            
            Spacer()
            
            Button(action: onNext) {
                Text(micGranted && speechGranted ? "Continue" : "Skip for Now")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 60)
            .padding(.bottom, 30)
        }
        .onAppear { checkPermissions() }
    }
    
    private func permissionRow(icon: String, title: String, description: String, isGranted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(isGranted ? .green : .orange)
                .frame(width: 30)
            
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
            
            Spacer()
            
            if isGranted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Grant") { action() }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.05)))
    }
    
    private func checkPermissions() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speechGranted = SFSpeechRecognizer.authorizationStatus() == .authorized
        // Screen recording permission can't be checked directly — just set to false
        screenGranted = false
    }
    
    private func requestMic() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            Task { @MainActor in
                micGranted = granted
            }
        }
    }
    
    private func requestSpeech() {
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                speechGranted = status == .authorized
            }
        }
    }
    
    private func requestScreen() {
        // ScreenCaptureKit will prompt automatically on first use
        // Direct the user to System Settings
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - API Key Step

struct APIKeyStep: View {
    let onFinish: () -> Void
    
    @State private var apiKey = ""
    @State private var isSaving = false
    
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            
            Image(systemName: "key.fill")
                .font(.system(size: 48))
                .foregroundStyle(.blue)
            
            Text("Claude API Key")
                .font(.title.bold())
            
            Text("To analyze meetings with AI, you'll need a Claude API key.\nYou can add this later in Settings.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            
            VStack(spacing: 12) {
                SecureField("sk-ant-...", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 60)
                
                Link("Get your key from console.anthropic.com →",
                     destination: URL(string: "https://console.anthropic.com/account/keys")!)
                    .font(.caption)
            }
            
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.green)
                Text("Stored securely in your Mac's Keychain")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            HStack(spacing: 16) {
                Button("Skip") { onFinish() }
                    .buttonStyle(.plain)
                
                Button(action: saveAndFinish) {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(apiKey.isEmpty ? "Finish Setup" : "Save & Continue")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isSaving)
            }
            .padding(.bottom, 30)
        }
    }
    
    private func saveAndFinish() {
        guard !apiKey.isEmpty else {
            onFinish()
            return
        }
        
        isSaving = true
        Task {
            try? ClaudeAPIClient.saveAPIKey(apiKey)
            isSaving = false
            onFinish()
        }
    }
}
