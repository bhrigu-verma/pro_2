import SwiftUI

// MARK: - MeetingDetailView
// Right pane showing meeting details with three tabs: Summary, Transcript, Actions.
// Includes export button and analysis trigger.

struct MeetingDetailView: View {
    let meeting: Meeting
    
    @Environment(AppState.self) private var appState
    @EnvironmentObject var coordinator: RecordingCoordinator
    @EnvironmentObject var storeManager: StoreManager
    
    @State private var isExporting = false
    @State private var exportFormat: ExportFormat = .markdown
    @State private var isEditingTitle = false
    @State private var editedTitle = ""
    
    var body: some View {
        @Bindable var state = appState
        
        VStack(spacing: 0) {
            // Header
            meetingHeader
            
            Divider()
            
            // Tab bar
            tabBar
            
            // Tab content
            tabContent
        }
        .inspector(isPresented: Binding(
            get: { appState.isQAPanelVisible },
            set: { appState.isQAPanelVisible = $0 }
        )) {
            QAPanelView()
                .inspectorColumnWidth(min: 300, ideal: 350, max: 450)
        }
    }
    
    // MARK: - Header
    
    private var meetingHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if isEditingTitle {
                    TextField("Meeting Title", text: $editedTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task {
                                await coordinator.updateMeetingTitle(id: meeting.id, title: editedTitle)
                                isEditingTitle = false
                            }
                        }
                } else {
                    Text(meeting.title)
                        .font(.title2.bold())
                        .onTapGesture(count: 2) {
                            editedTitle = meeting.title
                            isEditingTitle = true
                        }
                }
                
                Spacer()
                
                // Export
                Menu {
                    ForEach(ExportFormat.allCases) { format in
                        Button(format.rawValue) {
                            exportFormat = format
                            isExporting = true
                        }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                
                // Analyze
                if meeting.status == .transcribed {
                    Button(action: { Task { await coordinator.analyzeMeeting(id: meeting.id) } }) {
                        Label("Analyze", systemImage: "sparkles")
                    }
                    .disabled(appState.isAnalyzing)
                }
            }
            
            // Meta info
            HStack(spacing: 16) {
                Label(meeting.startDate.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                
                if meeting.endDate != nil {
                    Label(meeting.formattedDuration, systemImage: "clock")
                }
                
                if meeting.wordCount > 0 {
                    Label("\(meeting.wordCount) words", systemImage: "text.word.spacing")
                }
                
                if let sentiment = meeting.sentiment {
                    Label(sentiment, systemImage: "face.smiling")
                }
                
                Spacer()
                
                statusBadge
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            
            // Analysis progress
            if let progress = appState.analysisProgress, appState.isAnalyzing {
                ProgressView(value: progress.percentage) {
                    Text(progress.stage.description)
                        .font(.caption)
                }
                .tint(.blue)
            }
            
            // Topics
            if !meeting.topics.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(meeting.topics, id: \.self) { topic in
                            Text(topic)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(.blue.opacity(0.12)))
                                .foregroundStyle(.blue)
                        }
                    }
                }
            }
        }
        .padding()
        .fileExporter(isPresented: $isExporting,
                      document: ExportDocument(meeting: meeting, format: exportFormat),
                      contentType: exportFormat == .markdown ? .plainText : .plainText,
                      defaultFilename: "\(meeting.title).\(exportFormat.fileExtension)") { result in
            if case .failure(let error) = result {
                appState.showError("Export failed: \(error.localizedDescription)")
            }
        }
    }
    
    private var statusBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: meeting.status.symbolName)
            Text(meeting.status.rawValue.capitalized)
        }
        .font(.caption.bold())
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(statusColor.opacity(0.15)))
        .foregroundStyle(statusColor)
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
    
    // MARK: - Tab Bar
    
    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(DetailTab.allCases) { tab in
                Button(action: { appState.selectedDetailTab = tab }) {
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundStyle(appState.selectedDetailTab == tab ? .primary : .secondary)
                .background(
                    appState.selectedDetailTab == tab
                        ? RoundedRectangle(cornerRadius: 6).fill(.blue.opacity(0.1))
                        : nil
                )
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        .background(.bar)
    }
    
    // MARK: - Tab Content
    
    @ViewBuilder
    private var tabContent: some View {
        switch appState.selectedDetailTab {
        case .summary:
            SummaryTabView(meeting: meeting)
        case .transcript:
            TranscriptTabView(segments: appState.selectedMeetingSegments)
        case .actions:
            ActionsTabView(items: appState.selectedMeetingActionItems)
        }
    }
}

// MARK: - Summary Tab

struct SummaryTabView: View {
    let meeting: Meeting
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let summary = meeting.summary {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Summary")
                            .font(.headline)
                        Text(summary)
                            .textSelection(.enabled)
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Summary Yet", systemImage: "sparkles")
                    } description: {
                        Text("Analyze this meeting with Claude to generate a summary.")
                    }
                }
                
                if !meeting.decisions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Key Decisions")
                            .font(.headline)
                        ForEach(meeting.decisions, id: \.self) { decision in
                            HStack(alignment: .top) {
                                Image(systemName: "arrow.right.circle.fill")
                                    .foregroundStyle(.blue)
                                Text(decision)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Transcript Tab

struct TranscriptTabView: View {
    let segments: [TranscriptSegment]
    @State private var searchText = ""
    
    var filteredSegments: [TranscriptSegment] {
        guard !searchText.isEmpty else { return segments }
        return segments.filter { $0.text.localizedCaseInsensitiveContains(searchText) }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Search within transcript
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search transcript...", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(.bar)
            
            Divider()
            
            if segments.isEmpty {
                ContentUnavailableView {
                    Label("No Transcript", systemImage: "text.alignleft")
                } description: {
                    Text("Transcript segments will appear here during and after recording.")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(filteredSegments) { segment in
                            TranscriptSegmentRow(segment: segment, highlight: searchText)
                        }
                    }
                    .padding()
                }
            }
        }
    }
}

struct TranscriptSegmentRow: View {
    let segment: TranscriptSegment
    var highlight: String = ""
    
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(segment.formattedTimestamp)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                
                Text(segment.speaker)
                    .font(.caption2)
                    .foregroundStyle(.blue)
            }
            .frame(width: 80, alignment: .trailing)
            
            Text(segment.text)
                .textSelection(.enabled)
                .font(.body)
        }
    }
}

// MARK: - Actions Tab

struct ActionsTabView: View {
    let items: [ActionItem]
    @EnvironmentObject var coordinator: RecordingCoordinator
    
    var body: some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label("No Action Items", systemImage: "checklist")
            } description: {
                Text("Analyze the meeting with Claude to extract action items.")
            }
        } else {
            List {
                ForEach(items) { item in
                    ActionItemRow(item: item, onToggle: {
                        Task { await coordinator.toggleActionItem(id: item.id) }
                    })
                }
            }
            .listStyle(.inset)
        }
    }
}

struct ActionItemRow: View {
    let item: ActionItem
    let onToggle: () -> Void
    
    var body: some View {
        HStack(alignment: .top) {
            Button(action: onToggle) {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.isCompleted ? .green : .secondary)
            }
            .buttonStyle(.plain)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(item.task)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                
                HStack {
                    if let owner = item.owner {
                        Label(owner, systemImage: "person")
                    }
                    if let deadline = item.deadline {
                        Label(deadline, systemImage: "calendar")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Export Document

struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    
    let meeting: Meeting
    let format: ExportFormat
    
    init(meeting: Meeting, format: ExportFormat) {
        self.meeting = meeting
        self.format = format
    }
    
    init(configuration: ReadConfiguration) throws {
        fatalError("Reading not supported")
    }
    
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        // Since ExportManager is an actor, we prepare a simple version synchronously
        let text = "# \(meeting.title)\n\nExported from MeetingMind\n\nPlease use the export feature for full content."
        guard let data = text.data(using: .utf8) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return FileWrapper(regularFileWithContents: data)
    }
}

import UniformTypeIdentifiers
