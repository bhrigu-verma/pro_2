import SwiftUI

// MARK: - MeetingMindApp
// Application entry point. Minimal — delegates all logic to AppState and RecordingCoordinator.

@main
struct MeetingMindApp: App {
    
    @State private var appState = AppState()
    @StateObject private var storeManager = StoreManager()
    
    // Create coordinator lazily on the main actor
    @State private var coordinator: RecordingCoordinator?
    
    var body: some Scene {
        WindowGroup {
            MeetingMindView()
                .environment(appState)
                .environmentObject(storeManager)
                .environmentObject(coordinator ?? RecordingCoordinator(appState: appState))
                .task {
                    if coordinator == nil {
                        coordinator = RecordingCoordinator(appState: appState)
                    }
                    await performStartup()
                }
                .alert("Error", isPresented: $appState.showAlert) {
                    Button("OK", role: .cancel) { }
                } message: {
                    if let msg = appState.alertMessage {
                        Text(msg)
                    }
                }
                .sheet(isPresented: .constant(appState.showOnboarding)) {
                    OnboardingView()
                        .environment(appState)
                        .environmentObject(storeManager)
                }
                .sheet(isPresented: $appState.showPaywall) {
                    PaywallView()
                        .environmentObject(storeManager)
                }
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1100, height: 700)
        .commands {
            meetingCommands
        }
        
        #if os(macOS)
        Settings {
            SettingsView()
                .environment(appState)
                .environmentObject(storeManager)
        }
        #endif
    }
    
    // MARK: - Commands
    
    private var meetingCommands: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Recording") {
                Task {
                    await coordinator?.startRecording()
                }
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(appState.recordingState != .idle)
            
            Button("Stop Recording") {
                Task {
                    await coordinator?.stopRecording()
                }
            }
            .keyboardShortcut(".", modifiers: [.command])
            .disabled(!appState.recordingState.isActive)
            
            Divider()
        }
    }
    
    // MARK: - Startup
    
    private func performStartup() async {
        // Initialize database
        do {
            try await DatabaseManager.shared.initialize()
        } catch {
            appState.showError("Database initialization failed: \(error.localizedDescription)")
            return
        }
        
        // Check for abandoned recordings
        let recovery = RecoveryManager()
        do {
            let abandoned = try await recovery.checkForAbandonedRecordings()
            if !abandoned.isEmpty {
                appState.abandonedMeetings = abandoned
                appState.showRecoveryAlert = true
            }
        } catch {
            Log.database.error("Recovery check failed: \(error.localizedDescription)")
        }
        
        // Load meetings
        await coordinator?.loadMeetings()
        
        // Update store status
        await storeManager.updateProStatus()
        
        Log.ui.info("MeetingMind started successfully")
    }
}
