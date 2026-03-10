import Foundation
import AppKit

// MARK: - ExportManager
// Exports meeting notes in various formats: Markdown, Plain Text, PDF.

enum ExportFormat: String, CaseIterable, Identifiable {
    case markdown = "Markdown"
    case plainText = "Plain Text"
    case pdf = "PDF"
    
    var id: String { rawValue }
    
    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .plainText: return "txt"
        case .pdf: return "pdf"
        }
    }
    
    var utType: String {
        switch self {
        case .markdown: return "net.daringfireball.markdown"
        case .plainText: return "public.plain-text"
        case .pdf: return "com.adobe.pdf"
        }
    }
}

actor ExportManager {
    
    private let transcriptRepo = TranscriptRepository()
    private let actionItemRepo = ActionItemRepository()
    
    // MARK: - Markdown Export
    
    func toMarkdown(meeting: Meeting) async throws -> String {
        let segments = try await transcriptRepo.fetchFinalSegments(for: meeting.id)
        let actionItems = try await actionItemRepo.fetchItems(for: meeting.id)
        
        var md = "# \(meeting.title)\n\n"
        
        // Metadata
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
        dateFormatter.timeStyle = .short
        
        md += "**Date:** \(dateFormatter.string(from: meeting.startDate))  \n"
        md += "**Duration:** \(meeting.formattedDuration)  \n"
        
        if !meeting.topics.isEmpty {
            md += "**Topics:** \(meeting.topics.joined(separator: ", "))  \n"
        }
        
        if let sentiment = meeting.sentiment {
            md += "**Tone:** \(sentiment)  \n"
        }
        
        md += "\n---\n\n"
        
        // Summary
        if let summary = meeting.summary {
            md += "## Summary\n\n\(summary)\n\n"
        }
        
        // Decisions
        if !meeting.decisions.isEmpty {
            md += "## Decisions\n\n"
            for decision in meeting.decisions {
                md += "- \(decision)\n"
            }
            md += "\n"
        }
        
        // Action Items
        if !actionItems.isEmpty {
            md += "## Action Items\n\n"
            for item in actionItems {
                let checkbox = item.isCompleted ? "[x]" : "[ ]"
                var line = "- \(checkbox) \(item.task)"
                if let owner = item.owner { line += " *(Owner: \(owner))*" }
                if let deadline = item.deadline { line += " *(Due: \(deadline))*" }
                md += line + "\n"
            }
            md += "\n"
        }
        
        // Transcript
        if !segments.isEmpty {
            md += "## Transcript\n\n"
            for segment in segments {
                md += "**[\(segment.formattedTimestamp)] [\(segment.speaker)]:** \(segment.text)\n\n"
            }
        }
        
        return md
    }
    
    // MARK: - Plain Text Export
    
    func toPlainText(meeting: Meeting) async throws -> String {
        let segments = try await transcriptRepo.fetchFinalSegments(for: meeting.id)
        let actionItems = try await actionItemRepo.fetchItems(for: meeting.id)
        
        var text = "\(meeting.title)\n"
        text += String(repeating: "=", count: meeting.title.count) + "\n\n"
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
        dateFormatter.timeStyle = .short
        
        text += "Date: \(dateFormatter.string(from: meeting.startDate))\n"
        text += "Duration: \(meeting.formattedDuration)\n\n"
        
        if let summary = meeting.summary {
            text += "SUMMARY\n-------\n\(summary)\n\n"
        }
        
        if !meeting.decisions.isEmpty {
            text += "DECISIONS\n---------\n"
            for (i, decision) in meeting.decisions.enumerated() {
                text += "\(i + 1). \(decision)\n"
            }
            text += "\n"
        }
        
        if !actionItems.isEmpty {
            text += "ACTION ITEMS\n------------\n"
            for item in actionItems {
                let status = item.isCompleted ? "✓" : "○"
                var line = "\(status) \(item.task)"
                if let owner = item.owner { line += " [Owner: \(owner)]" }
                if let deadline = item.deadline { line += " [Due: \(deadline)]" }
                text += line + "\n"
            }
            text += "\n"
        }
        
        if !segments.isEmpty {
            text += "TRANSCRIPT\n----------\n"
            for segment in segments {
                text += "[\(segment.formattedTimestamp)] [\(segment.speaker)]: \(segment.text)\n"
            }
        }
        
        return text
    }
    
    // MARK: - PDF Export
    
    func toPDFData(meeting: Meeting) async throws -> Data {
        let markdown = try await toMarkdown(meeting: meeting)
        
        // Convert Markdown to attributed string for PDF rendering
        // Using a simple approach with NSAttributedString
        let htmlString = markdownToHTML(markdown)
        
        guard let htmlData = htmlString.data(using: .utf8) else {
            throw NSError(domain: "ExportManager", code: -1,
                         userInfo: [NSLocalizedDescriptionKey: "Failed to encode HTML"])
        }
        
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue,
        ]
        
        let attributedString = try NSAttributedString(data: htmlData, options: options, documentAttributes: nil)
        
        // Use NSPrintOperation to generate PDF
        let printInfo = NSPrintInfo()
        printInfo.paperSize = NSSize(width: 612, height: 792) // US Letter
        printInfo.topMargin = 72
        printInfo.bottomMargin = 72
        printInfo.leftMargin = 72
        printInfo.rightMargin = 72
        
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 468, height: 648))
        textView.textStorage?.setAttributedString(attributedString)
        
        let pdfData = textView.dataWithPDF(inside: textView.bounds)
        
        return pdfData
    }
    
    // MARK: - Helpers
    
    private func markdownToHTML(_ markdown: String) -> String {
        var html = "<html><head><style>"
        html += """
        body { font-family: -apple-system, Helvetica, Arial, sans-serif; font-size: 12pt; line-height: 1.5; color: #333; }
        h1 { font-size: 20pt; border-bottom: 2px solid #333; padding-bottom: 4pt; }
        h2 { font-size: 16pt; margin-top: 18pt; color: #555; }
        ul { padding-left: 20pt; }
        .timestamp { color: #888; font-size: 10pt; }
        .speaker { font-weight: bold; color: #0066cc; }
        hr { border: none; border-top: 1px solid #ccc; margin: 12pt 0; }
        """
        html += "</style></head><body>"
        
        // Simple markdown to HTML conversion
        let lines = markdown.components(separatedBy: "\n")
        for line in lines {
            if line.hasPrefix("# ") {
                html += "<h1>\(String(line.dropFirst(2)))</h1>"
            } else if line.hasPrefix("## ") {
                html += "<h2>\(String(line.dropFirst(3)))</h2>"
            } else if line.hasPrefix("- ") {
                html += "<li>\(String(line.dropFirst(2)))</li>"
            } else if line.hasPrefix("**") && line.contains(":**") {
                html += "<p>\(line)</p>"
            } else if line == "---" {
                html += "<hr>"
            } else if !line.isEmpty {
                html += "<p>\(line)</p>"
            }
        }
        
        html += "</body></html>"
        return html
    }
}
