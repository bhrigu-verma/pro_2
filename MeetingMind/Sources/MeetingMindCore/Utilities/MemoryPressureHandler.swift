import Foundation
import os

// MARK: - MemoryPressureHandler
// Monitors system memory pressure and takes action to reduce footprint.
// Uses DispatchSource.makeMemoryPressureSource for real-time notifications.

final class MemoryPressureHandler {
    
    static let shared = MemoryPressureHandler()
    
    private var source: DispatchSourceMemoryPressure?
    private var currentLevel: MemoryPressureLevel = .normal
    
    enum MemoryPressureLevel: String {
        case normal
        case warning
        case critical
    }
    
    /// Callback when memory pressure changes
    var onPressureChange: ((MemoryPressureLevel) -> Void)?
    
    private init() {}
    
    // MARK: - Start Monitoring
    
    func startMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .global(qos: .utility)
        )
        
        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            
            let event = source.data
            
            if event.contains(.critical) {
                self.handleCriticalPressure()
            } else if event.contains(.warning) {
                self.handleWarningPressure()
            }
        }
        
        source.setCancelHandler { [weak self] in
            self?.source = nil
        }
        
        source.resume()
        self.source = source
        
        Log.audio.info("Memory pressure monitoring started")
    }
    
    func stopMonitoring() {
        source?.cancel()
        source = nil
    }
    
    // MARK: - Pressure Handlers
    
    private func handleWarningPressure() {
        guard currentLevel != .warning else { return }
        currentLevel = .warning
        
        Log.audio.warning("Memory pressure: WARNING")
        
        // Release non-essential caches
        URLCache.shared.removeAllCachedResponses()
        
        Task { @MainActor in
            onPressureChange?(.warning)
        }
    }
    
    private func handleCriticalPressure() {
        currentLevel = .critical
        
        Log.audio.error("Memory pressure: CRITICAL")
        
        // Aggressive cleanup
        URLCache.shared.removeAllCachedResponses()
        
        // Notify the app to take drastic measures
        Task { @MainActor in
            onPressureChange?(.critical)
        }
        
        // Post notification for any listener
        NotificationCenter.default.post(
            name: Notification.Name("com.meetingmind.memoryPressure.critical"),
            object: nil
        )
    }
    
    // MARK: - Memory Info
    
    /// Returns current memory usage in bytes
    var currentMemoryUsage: UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        
        guard result == KERN_SUCCESS else { return 0 }
        return info.resident_size
    }
    
    /// Returns formatted memory usage string
    var formattedMemoryUsage: String {
        ByteCountFormatter.string(fromByteCount: Int64(currentMemoryUsage), countStyle: .memory)
    }
}
