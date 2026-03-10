import SwiftUI

// MARK: - MeetingMindView
// Root view with NavigationSplitView: sidebar (library) + detail.

struct MeetingMindView: View {
    @Environment(AppState.self) private var appState
    @EnvironmentObject var coordinator: RecordingCoordinator
    @EnvironmentObject var storeManager: StoreManager
    
    var body: some View {
        @Bindable var state = appState
        
        NavigationSplitView {
            MeetingLibraryView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
        } detail: {
            if let meetingID = appState.selectedMeetingID,
               let meeting = appState.selectedMeeting {
                MeetingDetailView(meeting: meeting)
            } else {
                emptyState
            }
        }
        .overlay(alignment: .bottom) {
            if appState.showRecordingMiniBar {
                RecordingMiniBar()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .toolbar {
            toolbarContent
        }
        .animation(.default, value: appState.showRecordingMiniBar)
    }
    
    // MARK: - Empty State
    
    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform.circle")
                .font(.system(size: 72))
                .foregroundStyle(.tertiary)
            
            Text("No Meeting Selected")
                .font(.title2)
                .foregroundStyle(.secondary)
            
            Text("Select a meeting from the sidebar or start a new recording.")
                .font(.body)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            
            if appState.recordingState == .idle {
                Button(action: { Task { await coordinator.startRecording() } }) {
                    Label("Start Recording", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - Toolbar
    
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if appState.recordingState == .idle {
                Button(action: {
                    Task {
                        // Check trial / paywall
                        if case .expired = storeManager.proStatus {
                            appState.showPaywall = true
                            return
                        }
                        await coordinator.startRecording()
                    }
                }) {
                    Label("Record", systemImage: "record.circle")
                }
                .help("Start recording (⌘R)")
            } else if appState.recordingState.isActive {
                Button(action: { Task { await coordinator.stopRecording() } }) {
                    Label("Stop", systemImage: "stop.circle.fill")
                        .foregroundStyle(.red)
                }
                .help("Stop recording (⌘.)")
            }
        }
        
        ToolbarItem(placement: .automatic) {
            if appState.selectedMeetingID != nil {
                Button(action: { appState.isQAPanelVisible.toggle() }) {
                    Label("Ask AI", systemImage: "bubble.left.and.text.bubble.right")
                }
                .help("Ask AI about this meeting")
            }
        }
    }
}
