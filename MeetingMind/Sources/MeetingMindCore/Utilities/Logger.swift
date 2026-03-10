import os
import Foundation

// MARK: - Unified Logger
// All logging goes through os.Logger for privacy-preserving, performant logging.
// Categories match subsystem areas for filtering in Console.app.

enum Log {
    static let audio = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.audio.rawValue
    )
    static let transcription = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.transcription.rawValue
    )
    static let claude = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.claude.rawValue
    )
    static let database = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.database.rawValue
    )
    static let ui = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.ui.rawValue
    )
    static let export = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.export.rawValue
    )
    static let storekit = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.storekit.rawValue
    )
    static let permissions = Logger(
        subsystem: BuildConfiguration.Logging.subsystem,
        category: BuildConfiguration.Logging.Category.permissions.rawValue
    )
}
