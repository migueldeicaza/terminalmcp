import Foundation
import Darwin

public class TerminalClient {
    private let socketPath: URL
    private var socketFd: Int32?
    private var isConnected = false
    private var connectTask: Task<Void, Error>?
    private var pendingRequests: [String: CheckedContinuation<ServerResponse, Error>] = [:]
    private var eventHandlers: [String: (ServerEvent) -> Void] = [:]
    private let requestLock = NSLock()
    private let timeout: TimeInterval = 30.0
    
    public init() {
        self.socketPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".terminalmcp")
            .appendingPathComponent("server.sock")
    }
    
    // MARK: - Public API
    
    public func request(_ action: TerminalAction) async throws -> String {
        // Auto-start server if not running and this is a start action
        if case .start = action {
            await tryAutoStartServer()
        }
        
        // Ensure we're connected
        try await connect()
        
        let request = createRequest(action)
        let response = try await sendRequest(request)
        
        if let error = response.error {
            throw TerminalClientError.serverError(error)
        }
        
        return response.result?.stringValue ?? ""
    }
    
    public func registerEventHandler(event: String, handler: @escaping (ServerEvent) -> Void) {
        eventHandlers[event] = handler
    }
    
    public func close() {
        isConnected = false
        connectTask?.cancel()
        
        if let socketFd = socketFd {
            Darwin.close(socketFd)
            self.socketFd = nil
        }
        
        // Reject all pending requests
        requestLock.withLock {
            for (_, continuation) in pendingRequests {
                continuation.resume(throwing: TerminalClientError.connectionClosed)
            }
            pendingRequests.removeAll()
        }
    }
    
    // MARK: - Connection Management
    
    private func connect() async throws {
        // If already connected, return immediately
        if isConnected && socketFd != nil {
            return
        }
        
        // If already connecting, wait for that
        if let connectTask = connectTask {
            return try await connectTask.value
        }
        
        // Start new connection
        connectTask = Task {
            try await doConnect()
        }
        
        return try await connectTask!.value
    }
    
    private func doConnect() async throws {
        // Check if server is running
        guard await isServerRunning() else {
            throw TerminalClientError.noServerRunning
        }
        
        try await connectToServer()
    }
    
    private func isServerRunning() async -> Bool {
        return FileManager.default.fileExists(atPath: socketPath.path)
    }
    
    private func connectToServer() async throws {
        // Create POSIX Unix domain socket
        let socketFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFd != -1 else {
            throw TerminalClientError.socketCreationFailed(String(cString: strerror(errno)))
        }
        
        // Connect to the socket path
        let socketPathCString = socketPath.path.cString(using: .utf8)!
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        
        guard socketPathCString.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(socketFd)
            throw TerminalClientError.socketPathTooLong
        }
        
        let pathSize = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            socketPathCString.withUnsafeBufferPointer { buffer in
                memcpy(ptr, buffer.baseAddress!, min(buffer.count, pathSize - 1))
            }
        }
        
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.connect(socketFd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        
        guard connectResult == 0 else {
            Darwin.close(socketFd)
            throw TerminalClientError.connectFailed(String(cString: strerror(errno)))
        }
        
        self.socketFd = socketFd
        self.isConnected = true
        
        // Start receiving messages in background
        Task {
            await receiveMessages()
        }
    }
    
    // MARK: - Message Handling
    
    private func receiveMessages() async {
        guard let socketFd = socketFd else { return }
        
        var buffer = ""
        let bufferSize = 4096
        let readBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { readBuffer.deallocate() }
        
        while isConnected {
            let bytesRead = read(socketFd, readBuffer, bufferSize)
            
            if bytesRead > 0 {
                let data = Data(bytes: readBuffer, count: bytesRead)
                if let string = String(data: data, encoding: .utf8) {
                    buffer += string
                    let lines = buffer.components(separatedBy: "\n")
                    buffer = lines.last ?? ""
                    
                    for line in lines.dropLast() {
                        if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                            await handleMessage(line: line)
                        }
                    }
                }
            } else if bytesRead == 0 {
                // Server disconnected
                break
            } else if errno != EINTR {
                print("Read error: \(String(cString: strerror(errno)))")
                break
            }
        }
        
        // Connection closed
        isConnected = false
        Darwin.close(socketFd)
        self.socketFd = nil
        
        // Reject all pending requests
        requestLock.withLock {
            for (_, continuation) in pendingRequests {
                continuation.resume(throwing: TerminalClientError.connectionClosed)
            }
            pendingRequests.removeAll()
        }
    }
    
    private func handleMessage(line: String) async {
        do {
            let data = line.data(using: .utf8) ?? Data()
            
            // Try to decode as ServerMessage first
            if let serverMessage = try? JSONDecoder().decode(ServerMessage.self, from: data) {
                switch serverMessage {
                case .response(let response):
                    await handleResponse(response)
                case .event(let eventMessage):
                    await handleEvent(eventMessage.event)
                }
            } else {
                // Fall back to direct ServerResponse decoding for compatibility
                let response = try JSONDecoder().decode(ServerResponse.self, from: data)
                await handleResponse(response)
            }
        } catch {
            print("Failed to parse message: \(error)")
        }
    }
    
    private func handleResponse(_ response: ServerResponse) async {
        requestLock.withLock {
            if let continuation = pendingRequests.removeValue(forKey: response.id) {
                continuation.resume(returning: response)
            }
        }
    }
    
    private func handleEvent(_ event: ServerEvent) async {
        let eventType: String
        
        switch event {
        case .output(_, _):
            eventType = "output"
        case .resize(_, _, _):
            eventType = "resize"
        case .exit(_, _):
            eventType = "exit"
        }
        
        if let handler = eventHandlers[eventType] {
            handler(event)
        }
    }
    
    // MARK: - Request Sending
    
    private func sendRequest(_ request: ServerRequest) async throws -> ServerResponse {
        guard isConnected, let socketFd = socketFd else {
            throw TerminalClientError.notConnected
        }
        
        return try await withCheckedThrowingContinuation { continuation in
            requestLock.withLock {
                pendingRequests[request.id] = continuation
            }
            
            // Set timeout
            Task {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                
                requestLock.withLock {
                    if let timeoutContinuation = pendingRequests.removeValue(forKey: request.id) {
                        timeoutContinuation.resume(throwing: TerminalClientError.requestTimeout)
                    }
                }
            }
            
            // Send request
            do {
                let data = try JSONEncoder().encode(request)
                let message = data + "\n".data(using: .utf8)!
                
                let bytesWritten = write(socketFd, message.withUnsafeBytes { $0.baseAddress! }, message.count)
                
                if bytesWritten != message.count {
                    requestLock.withLock {
                        if let failedContinuation = pendingRequests.removeValue(forKey: request.id) {
                            failedContinuation.resume(throwing: TerminalClientError.writeFailed)
                        }
                    }
                }
            } catch {
                requestLock.withLock {
                    if let failedContinuation = pendingRequests.removeValue(forKey: request.id) {
                        failedContinuation.resume(throwing: TerminalClientError.encodingError(error))
                    }
                }
            }
        }
    }
    
    // MARK: - Server Auto-start
    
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
}

// MARK: - Errors

public enum TerminalClientError: LocalizedError {
    case noServerRunning
    case notConnected
    case connectionClosed
    case requestTimeout
    case socketCreationFailed(String)
    case socketPathTooLong
    case connectFailed(String)
    case writeFailed
    case encodingError(Error)
    case serverError(String)
    
    public var errorDescription: String? {
        switch self {
        case .noServerRunning:
            return "No server running"
        case .notConnected:
            return "Not connected to server"
        case .connectionClosed:
            return "Server connection closed"
        case .requestTimeout:
            return "Request timeout"
        case .socketCreationFailed(let reason):
            return "Failed to create socket: \(reason)"
        case .socketPathTooLong:
            return "Socket path is too long"
        case .connectFailed(let reason):
            return "Failed to connect: \(reason)"
        case .writeFailed:
            return "Failed to write to socket"
        case .encodingError(let error):
            return "Encoding error: \(error.localizedDescription)"
        case .serverError(let message):
            return message
        }
    }
}