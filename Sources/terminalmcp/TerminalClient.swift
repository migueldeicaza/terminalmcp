import Foundation
import Network

public class TerminalClient {
    private let socketPath: URL
    private let timeout: TimeInterval = 30.0
    
    public init() {
        self.socketPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".terminalmcp")
            .appendingPathComponent("server.sock")
    }
    
    public func request(_ action: TerminalAction) async throws -> String {
        // Auto-start server if not running and this is a start action
        if case .start = action {
            await tryAutoStartServer()
        }
        
        let request = createRequest(action)
        let response = try await sendRequest(request)
        
        if let error = response.error {
            throw TerminalClientError.serverError(error)
        }
        
        return response.result?.stringValue ?? ""
    }
    
    private func sendRequest(_ request: ServerRequest) async throws -> ServerResponse {
        guard FileManager.default.fileExists(atPath: socketPath.path) else {
            throw TerminalClientError.noServerRunning
        }
        
        return try await withThrowingTaskGroup(of: ServerResponse.self) { group in
            group.addTask {
                try await self.performRequest(request)
            }
            
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(self.timeout * 1_000_000_000))
                throw TerminalClientError.requestTimeout
            }
            
            guard let result = try await group.next() else {
                throw TerminalClientError.requestTimeout
            }
            
            group.cancelAll()
            return result
        }
    }
    
    private func performRequest(_ request: ServerRequest) async throws -> ServerResponse {
        let connection = NWConnection(
            to: .unix(path: socketPath.path),
            using: .tcp
        )
        
        return try await withCheckedThrowingContinuation { continuation in
            var hasResumed = false
            
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    // Send the request
                    do {
                        let requestData = try JSONEncoder().encode(request)
                        let requestWithNewline = requestData + Data("\n".utf8)
                        
                        connection.send(content: requestWithNewline, completion: .contentProcessed { error in
                            if let error = error {
                                if !hasResumed {
                                    hasResumed = true
                                    continuation.resume(throwing: TerminalClientError.networkError(error))
                                }
                                return
                            }
                            
                            // Receive the response
                            connection.receive(minimumIncompleteLength: 1, maximumLength: 1024 * 1024) { data, _, isComplete, error in
                                if let error = error {
                                    if !hasResumed {
                                        hasResumed = true
                                        continuation.resume(throwing: TerminalClientError.networkError(error))
                                    }
                                    return
                                }
                                
                                guard let data = data else {
                                    if !hasResumed {
                                        hasResumed = true
                                        continuation.resume(throwing: TerminalClientError.noResponse)
                                    }
                                    return
                                }
                                
                                do {
                                    let response = try JSONDecoder().decode(ServerResponse.self, from: data)
                                    if !hasResumed {
                                        hasResumed = true
                                        continuation.resume(returning: response)
                                    }
                                } catch {
                                    if !hasResumed {
                                        hasResumed = true
                                        continuation.resume(throwing: TerminalClientError.invalidResponse(error))
                                    }
                                }
                                
                                connection.cancel()
                            }
                        })
                    } catch {
                        if !hasResumed {
                            hasResumed = true
                            continuation.resume(throwing: TerminalClientError.encodingError(error))
                        }
                    }
                    
                case .failed(let error):
                    if !hasResumed {
                        hasResumed = true
                        continuation.resume(throwing: TerminalClientError.connectionFailed(error))
                    }
                    
                default:
                    break
                }
            }
            
            connection.start(queue: .global())
        }
    }
    
    private func tryAutoStartServer() async {
        guard !FileManager.default.fileExists(atPath: socketPath.path) else {
            return
        }
        
        // Try to start the server in the background
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        process.arguments = ["--server"]
        
        do {
            try process.run()
            // Give it a moment to start up
            try await Task.sleep(nanoseconds: 500_000_000) // 500ms
        } catch {
            // Failed to auto-start, continue anyway
        }
    }
    
    public func close() {
        // Nothing to clean up for this implementation
    }
}

// MARK: - Errors

public enum TerminalClientError: LocalizedError {
    case noServerRunning
    case requestTimeout
    case networkError(Error)
    case connectionFailed(Error)
    case encodingError(Error)
    case invalidResponse(Error)
    case noResponse
    case serverError(String)
    
    public var errorDescription: String? {
        switch self {
        case .noServerRunning:
            return "No server running"
        case .requestTimeout:
            return "Request timeout"
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        case .connectionFailed(let error):
            return "Connection failed: \(error.localizedDescription)"
        case .encodingError(let error):
            return "Encoding error: \(error.localizedDescription)"
        case .invalidResponse(let error):
            return "Invalid response: \(error.localizedDescription)"
        case .noResponse:
            return "No response from server"
        case .serverError(let message):
            return message
        }
    }
}
