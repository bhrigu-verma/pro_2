import SwiftUI

// MARK: - MeetingLibraryView
// Sidebar showing all meetings grouped by date. Supports search, context menu, delete.

struct MeetingLibraryView: View {
    @Environment(AppState.self) private var appState
    @EnvironmentObject var coordinator: RecordingCoordinator
    
    var body: some View {
        @Bindable var state = appState
        
        List(selection: Binding(
            get: { appState.selectedMeetingID },
            set: { id in Task { await coordinator.selectMeeting(id: id) } }
        )) {
            ForEach(appState.groupedMeetings, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.meetings) { meeting in
                        MeetingRow(meeting: meeting)
                            .tag(meeting.id)
                            .contextMenu {
                                contextMenu(for: meeting)
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: Binding(
            get: { appState.searchQuery },
            set: { appState.searchQuery = $0 }
        ), prompt: "Search meetings")
        .overlay {
            if appState.meetings.isEmpty {
                ContentUnavailableView {
                    Label("No Meetings", systemImage: "waveform.slash")
                } description: {
                    Text("Start a recording to capture your first meeting.")
                }
            }
        }
    }
    
    // MARK: - Context Menu
    
    @ViewBuilder
    private func contextMenu(for meeting: Meeting) -> some View {
        if meeting.status == .transcribed {
            Button("Analyze with Claude") {
                Task { await coordinator.analyzeMeeting(id: meeting.id) }
            }
        }
        
        Divider()
        
        Button("Delete", role: .destructive) {
            Task { await coordinator.deleteMeeting(id: meeting.id) }
        }
    }
}

// MARK: - Meeting Row

struct MeetingRow: View {
    let meeting: Meeting
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(meeting.title)
                    .font(.headline)
                    .lineLimit(1)
                
                Spacer()
                
                Image(systemName: meeting.status.symbolName)
                    .foregroundStyle(statusColor)
                    .font(.caption)
            }
            
            HStack {
                Text(meeting.startDate, style: .time)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                if meeting.endDate != nil {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(meeting.formattedDuration)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                if meeting.wordCount > 0 {
                    Text("\(meeting.wordCount) words")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            
            if let summary = meeting.summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
    
    private var statusColor: Color {
        switch meeting.status {
        case .recording: return .red
        case .processing: return .orange
        case .transcribed: return .blue
        case .analyzed: return .green
        case .failed: return .red
        case .cancelled: return .gray
        }
    }
}
