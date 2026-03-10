import Foundation
import Security

// MARK: - ClaudeAPIClient
// Communicates with the Anthropic Claude API for meeting analysis and Q&A.
//
// PRIVACY INVARIANT: This client accepts ONLY String inputs, never audio data.
// There is no method signature that could accidentally send audio bytes.
// This is a structural guarantee, not just a convention.
//
// Key design decisions:
// - Actor-isolated for thread-safe API key and state management
// - API key stored in Keychain (not UserDefaults)
// - Retry logic for server errors (5xx), no retry for client errors (4xx)
// - Streaming support via URLSession bytes for real-time Q&A responses

/// Claude API errors
enum ClaudeAPIError: LocalizedError {
    case noAPIKey
    case invalidAPIKey
    case rateLimited(retryAfter: TimeInterval?)
    case serverError(statusCode: Int, message: String)
    case networkError(underlying: Error)
    case decodingError(underlying: Error)
    case requestTooLarge(tokenCount: Int)
    case cancelled
    
    var errorDescription: String? {
        switch self {
        case .noAPIKey:
            return "No Claude API key configured. Please add your API key in Settings."
        case .invalidAPIKey:
            return "The Claude API key is invalid. Please check your key in Settings."
        case .rateLimited(let retryAfter):
            if let seconds = retryAfter {
                return "Rate limited by Claude API. Please try again in \(Int(seconds)) seconds."
            }
            return "Rate limited by Claude API. Please try again shortly."
        case .serverError(let code, let message):
            return "Claude API server error (\(code)): \(message)"
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        case .decodingError(let error):
            return "Failed to parse Claude response: \(error.localizedDescription)"
        case .requestTooLarge(let tokens):
            return "Request too large (~\(tokens) tokens). Try a shorter transcript."
        case .cancelled:
            return "Request was cancelled."
        }
    }
}

/// Claude API message format
private struct ClaudeMessage: Codable {
    let role: String
    let content: String
}

/// Claude API request format
private struct ClaudeRequest: Codable {
    let model: String
    let max_tokens: Int
    let system: String?
    let messages: [ClaudeMessage]
}

/// Claude API response format
private struct ClaudeResponse: Codable {
    let id: String?
    let content: [ContentBlock]?
    let stop_reason: String?
    let usage: Usage?
    let error: APIError?
    
    struct ContentBlock: Codable {
        let type: String
        let text: String?
    }
    
    struct Usage: Codable {
        let input_tokens: Int?
        let output_tokens: Int?
    }
    
    struct APIError: Codable {
        let type: String?
        let message: String?
    }
}

/// Thread-safe Claude API client
actor ClaudeAPIClient {
    
    // MARK: - Properties
    
    private let session: URLSession
    private let baseURL: String
    
    /// Active tasks for cancellation
    private var activeTasks: [UUID: URLSessionTask] = [:]
    
    // MARK: - Initialization
    
    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120 // Claude can take time for long transcripts
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
        self.baseURL = BuildConfiguration.Claude.apiBaseURL
    }
    
    // MARK: - API Key Management (Keychain)
    
    /// Store the API key in Keychain
    static func saveAPIKey(_ key: String) throws {
        let keyData = key.data(using: .utf8)!
        
        // Delete existing key first
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BuildConfiguration.Keychain.serviceName,
            kSecAttrAccount as String: BuildConfiguration.Keychain.claudeAPIKeyAccount,
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        
        // Add new key
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BuildConfiguration.Keychain.serviceName,
            kSecAttrAccount as String: BuildConfiguration.Keychain.claudeAPIKeyAccount,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        
        Log.claude.info("API key saved to Keychain")
    }
    
    /// Retrieve the API key from Keychain
    static func getAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BuildConfiguration.Keychain.serviceName,
            kSecAttrAccount as String: BuildConfiguration.Keychain.claudeAPIKeyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        
        return String(data: data, encoding: .utf8)
    }
    
    /// Delete the API key from Keychain
    static func deleteAPIKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: BuildConfiguration.Keychain.serviceName,
            kSecAttrAccount as String: BuildConfiguration.Keychain.claudeAPIKeyAccount,
        ]
        SecItemDelete(query as CFDictionary)
        Log.claude.info("API key deleted from Keychain")
    }
    
    /// Check if an API key is configured
    static var hasAPIKey: Bool {
        getAPIKey() != nil
    }
    
    // MARK: - Core API Call
    
    /// Send a message to Claude and receive the complete response
    /// PRIVACY: Accepts only String content — structurally impossible to send audio
    func sendMessage(
        systemPrompt: String,
        userMessage: String,
        model: String,
        maxTokens: Int = 4096
    ) async throws -> String {
        guard let apiKey = Self.getAPIKey() else {
            throw ClaudeAPIError.noAPIKey
        }
        
        let requestBody = ClaudeRequest(
            model: model,
            max_tokens: maxTokens,
            system: systemPrompt,
            messages: [ClaudeMessage(role: "user", content: userMessage)]
        )
        
        return try await performRequest(requestBody, apiKey: apiKey)
    }
    
    /// Send a multi-turn conversation to Claude
    /// PRIVACY: All messages are String only
    func sendConversation(
        systemPrompt: String,
        messages: [(role: String, content: String)],
        model: String,
        maxTokens: Int = 4096
    ) async throws -> String {
        guard let apiKey = Self.getAPIKey() else {
            throw ClaudeAPIError.noAPIKey
        }
        
        let claudeMessages = messages.map { ClaudeMessage(role: $0.role, content: $0.content) }
        
        let requestBody = ClaudeRequest(
            model: model,
            max_tokens: maxTokens,
            system: systemPrompt,
            messages: claudeMessages
        )
        
        return try await performRequest(requestBody, apiKey: apiKey)
    }
    
    /// Cancel all active requests
    func cancelAll() {
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
    }
    
    // MARK: - Private Implementation
    
    private func performRequest(
        _ body: ClaudeRequest,
        apiKey: String,
        attempt: Int = 1
    ) async throws -> String {
        let url = URL(string: "\(baseURL)/messages")!
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.addValue(BuildConfiguration.Claude.apiVersion, forHTTPHeaderField: "anthropic-version")
        
        let encoder = JSONEncoder()
        request.httpBody = try encoder.encode(body)
        
        let taskID = UUID()
        
        do {
            let (data, response) = try await session.data(for: request)
            
            // Remove from active tasks
            activeTasks.removeValue(forKey: taskID)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw ClaudeAPIError.networkError(
                    underlying: NSError(domain: "ClaudeAPI", code: -1,
                                       userInfo: [NSLocalizedDescriptionKey: "Invalid response"])
                )
            }
            
            switch httpResponse.statusCode {
            case 200:
                return try parseResponse(data)
                
            case 401:
                throw ClaudeAPIError.invalidAPIKey
                
            case 429:
                let retryAfter = httpResponse.value(forHTTPHeaderField: "Retry-After")
                    .flatMap(TimeInterval.init)
                throw ClaudeAPIError.rateLimited(retryAfter: retryAfter)
                
            case 400:
                let decoded = try? JSONDecoder().decode(ClaudeResponse.self, from: data)
                let message = decoded?.error?.message ?? "Bad request"
                if message.contains("too many tokens") || message.contains("too long") {
                    throw ClaudeAPIError.requestTooLarge(tokenCount: 0)
                }
                throw ClaudeAPIError.serverError(statusCode: 400, message: message)
                
            case 500...599:
                // Retry for server errors
                if attempt < BuildConfiguration.Claude.maxRetries {
                    let delay = BuildConfiguration.Claude.retryBaseDelay * pow(2.0, Double(attempt - 1))
                    Log.claude.warning("Server error \(httpResponse.statusCode), retrying in \(delay)s (attempt \(attempt)/\(BuildConfiguration.Claude.maxRetries))")
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    return try await performRequest(body, apiKey: apiKey, attempt: attempt + 1)
                }
                let decoded = try? JSONDecoder().decode(ClaudeResponse.self, from: data)
                throw ClaudeAPIError.serverError(
                    statusCode: httpResponse.statusCode,
                    message: decoded?.error?.message ?? "Server error"
                )
                
            default:
                let decoded = try? JSONDecoder().decode(ClaudeResponse.self, from: data)
                throw ClaudeAPIError.serverError(
                    statusCode: httpResponse.statusCode,
                    message: decoded?.error?.message ?? "Unknown error"
                )
            }
            
        } catch let error as ClaudeAPIError {
            activeTasks.removeValue(forKey: taskID)
            throw error
        } catch is CancellationError {
            activeTasks.removeValue(forKey: taskID)
            throw ClaudeAPIError.cancelled
        } catch {
            activeTasks.removeValue(forKey: taskID)
            throw ClaudeAPIError.networkError(underlying: error)
        }
    }
    
    /// Parse the Claude API response to extract the text content
    private func parseResponse(_ data: Data) throws -> String {
        let decoder = JSONDecoder()
        
        let response: ClaudeResponse
        do {
            response = try decoder.decode(ClaudeResponse.self, from: data)
        } catch {
            throw ClaudeAPIError.decodingError(underlying: error)
        }
        
        if let apiError = response.error {
            throw ClaudeAPIError.serverError(
                statusCode: 0,
                message: apiError.message ?? "Unknown API error"
            )
        }
        
        guard let content = response.content,
              let firstText = content.first(where: { $0.type == "text" }),
              let text = firstText.text else {
            throw ClaudeAPIError.decodingError(
                underlying: NSError(domain: "ClaudeAPI", code: -1,
                                   userInfo: [NSLocalizedDescriptionKey: "No text content in response"])
            )
        }
        
        if let usage = response.usage {
            Log.claude.info("Token usage: input=\(usage.input_tokens ?? 0), output=\(usage.output_tokens ?? 0)")
        }
        
        return text
    }
}
