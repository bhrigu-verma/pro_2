import Foundation
import AVFoundation

// MARK: - RecordingCoordinator
// Owns the complete recording lifecycle: start → capture → transcribe → stop → analyze.
// This is the single point of coordination. Views call methods here, never on engines directly.
//
// Key design decisions:
// - All state changes published to AppState
// - Handles all failure modes with user-facing error messages
// - Saves transcript segments incrementally (crash-safe)
// - Auto-triggers analysis if configured

@MainActor
final class RecordingCoordinator: ObservableObject {
    
    // MARK: - Properties
    
    private let appState: AppState
    private let captureEngine = AudioCaptureEngine()
    private let meetingRepo = MeetingRepository()
    private let transcriptRepo = TranscriptRepository()
    private let actionItemRepo = ActionItemRepository()
    private let calendarIntegration = CalendarIntegration()
    
    private var transcriptionCoordinator: TranscriptionCoordinator?
    private var transcriptConsumerTask: Task<Void, Never>?
    private var durationTimer: Task<Void, Never>?
    private var currentMeeting: Meeting?
    private var segmentIndex: Int = 0
    
    /// The meeting analyzer (lazy — only created when needed)
    private lazy var analyzer = MeetingAnalyzer()
    
    /// The Q&A engine
    let meetingQA = MeetingQA()
    
    // MARK: - Initialization
    
    init(appState: AppState) {
        self.appState = appState
        
        // Set up capture engine state callback
        captureEngine.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.appState.captureStateDescription = state.description
            }
        }
    }
    
    // MARK: - Start Recording
    
    func startRecording() async {
        guard appState.recordingState == .idle else {
            Log.audio.warning("Cannot start recording — already in state: \(String(describing: self.appState.recordingState))")
            return
        }
        
        appState.recordingState = .recording
        
        // Create a new meeting
        var meeting = Meeting()
        currentMeeting = meeting
        appState.recordingMeetingID = meeting.id
        appState.liveTranscriptSegments = []
        appState.liveWordCount = 0
        appState.recordingDuration = 0
        segmentIndex = 0
        
        // Save meeting to database immediately
        do {
            try await meetingRepo.insert(meeting)
        } catch {
            appState.showError("Failed to create meeting record: \(error.localizedDescription)")
            appState.recordingState = .idle
            return
        }
        
        // Configure capture engine
        captureEngine.saveAudioToFile = UserDefaults.standard.bool(
            forKey: BuildConfiguration.UserDefaultsKey.saveAudioRecording
        )
        
        // Start audio capture
        let audioStream: AsyncStream<TaggedAudioBuffer>
        do {
            audioStream = try await captureEngine.startCapture(meetingID: meeting.id)
        } catch {
            appState.showError("Failed to start audio capture: \(error.localizedDescription)")
            meeting.status = .failed
            meeting.errorMessage = error.localizedDescription
            try? await meetingRepo.update(meeting)
            appState.recordingState = .idle
            return
        }
        
        // Start transcription
        let preferredMode: TranscriptionMode = {
            let stored = UserDefaults.standard.string(forKey: BuildConfiguration.UserDefaultsKey.preferredTranscriptionEngine)
            return TranscriptionMode(rawValue: stored ?? "") ?? .appleSpeech
        }()
        
        let coordinator = TranscriptionCoordinator(mode: preferredMode)
        self.transcriptionCoordinator = coordinator
        
        do {
            let transcriptStream = try await coordinator.startTranscription(audioStream: audioStream)
            
            // Consume transcript entries
            transcriptConsumerTask = Task { [weak self] in
                for await entry in transcriptStream {
                    guard let self = self else { break }
                    await self.handleTranscriptEntry(entry)
                }
            }
        } catch {
            Log.transcription.error("Failed to start transcription: \(error.localizedDescription)")
            // Continue recording even without transcription — audio is still being captured
            appState.showError("Live transcription unavailable: \(error.localizedDescription)")
        }
        
        // Start duration timer
        startDurationTimer()
        
        // Show recording mini bar
        appState.showRecordingMiniBar = true
        
        // Try to match with calendar event
        await matchCalendarEvent(for: meeting)
        
        // Reload meetings list
        await loadMeetings()
        
        Log.audio.info("Recording started for meeting: \(meeting.id)")
    }
    
    // MARK: - Stop Recording
    
    func stopRecording() async {
        guard appState.recordingState == .recording else { return }
        
        appState.recordingState = .stopping
        
        // Stop duration timer
        durationTimer?.cancel()
        durationTimer = nil
        
        // Stop transcription
        if let coordinator = transcriptionCoordinator {
            await coordinator.stopTranscription()
        }
        
        // Cancel transcript consumer
        transcriptConsumerTask?.cancel()
        transcriptConsumerTask = nil
        
        // Stop audio capture
        let audioFileURL = await captureEngine.stopCapture()
        
        // Update meeting
        guard var meeting = currentMeeting else { return }
        meeting.endDate = Date()
        meeting.status = .processing
        
        if let url = audioFileURL {
            meeting.audioFilePath = url.lastPathComponent
        }
        
        // Calculate word count
        let wordCount = appState.liveWordCount
        meeting.wordCount = wordCount
        meeting.transcriptionEngine = transcriptionCoordinator?.mode.rawValue
        
        do {
            try await meetingRepo.update(meeting)
        } catch {
            Log.database.error("Failed to update meeting on stop: \(error.localizedDescription)")
        }
        
        appState.recordingState = .processing
        appState.showRecordingMiniBar = false
        
        // Update status to transcribed
        meeting.status = .transcribed
        try? await meetingRepo.update(meeting)
        
        // Auto-analyze if configured
        if UserDefaults.standard.bool(forKey: BuildConfiguration.UserDefaultsKey.autoAnalyzeOnStop) {
            await analyzeCurrentMeeting()
        }
        
        appState.recordingState = .idle
        appState.recordingMeetingID = nil
        currentMeeting = nil
        
        await loadMeetings()
        
        Log.audio.info("Recording stopped")
    }
    
    // MARK: - Cancel Recording
    
    func cancelRecording() async {
        guard appState.recordingState == .recording else { return }
        
        durationTimer?.cancel()
        transcriptConsumerTask?.cancel()
        
        if let coordinator = transcriptionCoordinator {
            await coordinator.stopTranscription()
        }
        
        await captureEngine.cancelCapture()
        
        // Delete the meeting record
        if let meeting = currentMeeting {
            try? await meetingRepo.delete(id: meeting.id)
        }
        
        appState.recordingState = .idle
        appState.showRecordingMiniBar = false
        appState.recordingMeetingID = nil
        appState.liveTranscriptSegments = []
        currentMeeting = nil
        
        await loadMeetings()
        
        Log.audio.info("Recording cancelled")
    }
    
    // MARK: - Analysis
    
    func analyzeMeeting(id: UUID) async {
        guard let meeting = try? await meetingRepo.fetch(id: id) else { return }
        
        appState.analysisProgress = AnalysisProgress(stage: .preparing)
        
        do {
            let result = try await analyzer.analyzeMeeting(meeting) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.appState.analysisProgress = progress
                }
            }
            
            // Reload the meeting to show results
            await loadMeetingDetail(id: id)
            await loadMeetings()
            
            appState.analysisProgress = AnalysisProgress(stage: .complete)
            
            // Clear progress after a delay
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self.appState.analysisProgress = nil
            }
            
        } catch {
            appState.analysisProgress = AnalysisProgress(stage: .failed, detail: error.localizedDescription)
            appState.showError("Analysis failed: \(error.localizedDescription)")
        }
    }
    
    func analyzeCurrentMeeting() async {
        guard let meetingID = currentMeeting?.id ?? appState.selectedMeetingID else { return }
        await analyzeMeeting(id: meetingID)
    }
    
    // MARK: - Q&A
    
    func askQuestion(_ question: String) async {
        guard let meetingID = appState.selectedMeetingID else { return }
        
        appState.isQAProcessing = true
        
        // Add user message to conversation
        let userMsg = QAMessage(role: .user, content: question)
        appState.qaConversation.append(userMsg)
        
        do {
            // Get latest transcript
            let transcript = try await transcriptRepo.fullTranscriptText(for: meetingID)
            await meetingQA.setMeeting(id: meetingID, transcript: transcript)
            
            let response = try await meetingQA.ask(question: question)
            appState.qaConversation.append(response)
        } catch {
            let errorMsg = QAMessage(role: .assistant, content: "Sorry, I couldn't process that question: \(error.localizedDescription)")
            appState.qaConversation.append(errorMsg)
        }
        
        appState.isQAProcessing = false
    }
    
    func clearQAHistory() async {
        await meetingQA.clearHistory()
        appState.qaConversation = []
    }
    
    // MARK: - Data Loading
    
    func loadMeetings() async {
        do {
            let meetings = try await meetingRepo.fetchAll()
            appState.meetings = meetings
        } catch {
            Log.database.error("Failed to load meetings: \(error.localizedDescription)")
        }
    }
    
    func loadMeetingDetail(id: UUID) async {
        do {
            let segments = try await transcriptRepo.fetchSegments(for: id)
            appState.selectedMeetingSegments = segments
            
            let items = try await actionItemRepo.fetchItems(for: id)
            appState.selectedMeetingActionItems = items
        } catch {
            Log.database.error("Failed to load meeting detail: \(error.localizedDescription)")
        }
    }
    
    func selectMeeting(id: UUID?) async {
        appState.selectedMeetingID = id
        if let id = id {
            await loadMeetingDetail(id: id)
            // Clear Q&A when switching meetings
            appState.qaConversation = []
        }
    }
    
    func deleteMeeting(id: UUID) async {
        do {
            try await meetingRepo.delete(id: id)
            if appState.selectedMeetingID == id {
                appState.selectedMeetingID = nil
            }
            await loadMeetings()
        } catch {
            appState.showError("Failed to delete meeting: \(error.localizedDescription)")
        }
    }
    
    func updateMeetingTitle(id: UUID, title: String) async {
        do {
            if var meeting = try await meetingRepo.fetch(id: id) {
                meeting.title = title
                try await meetingRepo.update(meeting)
                await loadMeetings()
            }
        } catch {
            Log.database.error("Failed to update meeting title: \(error.localizedDescription)")
        }
    }
    
    func toggleActionItem(id: UUID) async {
        do {
            try await actionItemRepo.toggleCompletion(id: id)
            if let meetingID = appState.selectedMeetingID {
                await loadMeetingDetail(id: meetingID)
            }
        } catch {
            Log.database.error("Failed to toggle action item: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Private Methods
    
    private func handleTranscriptEntry(_ entry: TranscriptEntry) async {
        // Update live UI
        appState.addLiveSegment(entry)
        
        // Save final segments to database immediately (crash-safe)
        if entry.isFinal, let meetingID = currentMeeting?.id {
            let segment = TranscriptSegment(
                meetingID: meetingID,
                entry: entry,
                sequenceIndex: segmentIndex
            )
            segmentIndex += 1
            
            do {
                try await transcriptRepo.insert(segment)
            } catch {
                Log.database.error("Failed to save transcript segment: \(error.localizedDescription)")
            }
        }
    }
    
    private func startDurationTimer() {
        let startDate = Date()
        durationTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
                guard let self = self else { break }
                await MainActor.run {
                    self.appState.recordingDuration = Date().timeIntervalSince(startDate)
                }
            }
        }
    }
    
    private func matchCalendarEvent(for meeting: Meeting) async {
        guard UserDefaults.standard.bool(forKey: BuildConfiguration.UserDefaultsKey.calendarIntegrationEnabled) else {
            return
        }
        
        do {
            let candidates = try await calendarIntegration.findMatchingEvents(around: meeting.startDate)
            
            if let bestMatch = candidates.first {
                // Auto-set title from calendar event
                var updated = meeting
                updated.title = bestMatch.title
                updated.calendarEventID = bestMatch.id
                currentMeeting = updated
                try await meetingRepo.update(updated)
                
                Log.ui.info("Matched meeting with calendar event: \(bestMatch.title)")
            }
        } catch {
            // Calendar matching is non-critical — silently continue
            Log.ui.debug("Calendar matching skipped: \(error.localizedDescription)")
        }
    }
}
