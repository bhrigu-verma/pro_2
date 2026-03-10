import SwiftUI

// MARK: - QAPanelView
// Inspector panel for asking Claude questions about the selected meeting.
// Shows conversation history, input field, loading state.

struct QAPanelView: View {
    @Environment(AppState.self) private var appState
    @EnvironmentObject var coordinator: RecordingCoordinator
    
    @State private var questionText = ""
    @FocusState private var isInputFocused: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            header
            
            Divider()
            
            // Conversation
            conversationView
            
            Divider()
            
            // Input
            inputBar
        }
        .navigationTitle("Ask AI")
    }
    
    // MARK: - Header
    
    private var header: some View {
        HStack {
            Label("Ask AI", systemImage: "bubble.left.and.text.bubble.right")
                .font(.headline)
            
            Spacer()
            
            if !appState.qaConversation.isEmpty {
                Button(action: { Task { await coordinator.clearQAHistory() } }) {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("Clear conversation")
            }
        }
        .padding()
    }
    
    // MARK: - Conversation
    
    private var conversationView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if appState.qaConversation.isEmpty {
                    emptyConversation
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(appState.qaConversation.enumerated()), id: \.offset) { index, message in
                            MessageBubble(message: message)
                                .id(index)
                        }
                        
                        if appState.isQAProcessing {
                            HStack {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Thinking...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .id("loading")
                        }
                    }
                    .padding()
                }
            }
            .onChange(of: appState.qaConversation.count) { _, newCount in
                withAnimation {
                    proxy.scrollTo(newCount - 1, anchor: .bottom)
                }
            }
        }
    }
    
    private var emptyConversation: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
            
            Text("Ask anything about this meeting")
                .font(.headline)
                .foregroundStyle(.secondary)
            
            VStack(alignment: .leading, spacing: 8) {
                suggestionButton("What were the key decisions?")
                suggestionButton("Summarize the action items")
                suggestionButton("What topics were discussed?")
                suggestionButton("Who talked the most?")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
    
    private func suggestionButton(_ text: String) -> some View {
        Button(action: {
            questionText = text
            sendQuestion()
        }) {
            HStack {
                Image(systemName: "arrow.right.circle")
                    .foregroundStyle(.blue)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.blue.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Input Bar
    
    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask a question...", text: $questionText, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .focused($isInputFocused)
                .onSubmit {
                    sendQuestion()
                }
            
            Button(action: sendQuestion) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(questionText.isEmpty ? .tertiary : .blue)
            }
            .buttonStyle(.plain)
            .disabled(questionText.isEmpty || appState.isQAProcessing)
        }
        .padding()
    }
    
    // MARK: - Actions
    
    private func sendQuestion() {
        let question = questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        questionText = ""
        
        Task {
            await coordinator.askQuestion(question)
        }
    }
}

// MARK: - Message Bubble

struct MessageBubble: View {
    let message: QAMessage
    
    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 40) }
            
            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                Text(message.role == .user ? "You" : "Claude")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                
                Text(message.content)
                    .textSelection(.enabled)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(message.role == .user ? .blue.opacity(0.15) : .secondary.opacity(0.1))
                    )
            }
            
            if message.role == .assistant { Spacer(minLength: 40) }
        }
    }
}
