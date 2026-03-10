import SwiftUI

// MARK: - RecordingMiniBar
// Floating bar at bottom of window showing recording status.
// Always visible during recording. Shows duration, waveform indicator, last transcript line.
// Stop and cancel buttons. Minimally intrusive.

struct RecordingMiniBar: View {
    @Environment(AppState.self) private var appState
    @EnvironmentObject var coordinator: RecordingCoordinator
    
    @State private var waveformPhase: CGFloat = 0
    
    var body: some View {
        HStack(spacing: 16) {
            // Recording indicator
            HStack(spacing: 8) {
                recordingDot
                
                Text(formattedDuration)
                    .font(.system(.body, design: .monospaced).bold())
                    .foregroundStyle(.red)
            }
            
            // Waveform animation
            waveform
            
            // Last transcript line
            Text(appState.lastTranscriptLines)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            // Word count
            Text("\(appState.liveWordCount) words")
                .font(.caption)
                .foregroundStyle(.secondary)
            
            // Controls
            HStack(spacing: 8) {
                Button(action: { Task { await coordinator.cancelRecording() } }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Cancel recording")
                
                Button(action: { Task { await coordinator.stopRecording() } }) {
                    Image(systemName: "stop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Stop recording (⌘.)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }
    
    // MARK: - Recording Dot
    
    private var recordingDot: some View {
        Circle()
            .fill(.red)
            .frame(width: 10, height: 10)
            .modifier(PulseModifier())
    }
    
    // MARK: - Waveform
    
    private var waveform: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(.red.opacity(0.6))
                    .frame(width: 3, height: waveHeight(for: i))
                    .animation(
                        .easeInOut(duration: 0.4)
                            .repeatForever(autoreverses: true)
                            .delay(Double(i) * 0.1),
                        value: waveformPhase
                    )
            }
        }
        .frame(height: 20)
        .onAppear { waveformPhase = 1 }
    }
    
    private func waveHeight(for index: Int) -> CGFloat {
        let heights: [CGFloat] = [8, 16, 12, 18, 10]
        return heights[index % heights.count]
    }
    
    // MARK: - Duration Formatting
    
    private var formattedDuration: String {
        let total = Int(appState.recordingDuration)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }
}

// MARK: - Pulse Animation Modifier

struct PulseModifier: ViewModifier {
    @State private var isPulsing = false
    
    func body(content: Content) -> some View {
        content
            .scaleEffect(isPulsing ? 1.3 : 1.0)
            .opacity(isPulsing ? 0.6 : 1.0)
            .animation(
                .easeInOut(duration: 0.8)
                    .repeatForever(autoreverses: true),
                value: isPulsing
            )
            .onAppear { isPulsing = true }
    }
}
