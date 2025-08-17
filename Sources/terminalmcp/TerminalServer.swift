import Foundation
import Network
import Darwin

public class TerminalServer {
    private let socketPath: URL
    private let manager = TerminalManager()
    private var isRunning = false
    private var clients: [String: Int32] = [:]
    private var sessionSubscribers: [String: Set<String>] = [:]
    private var clientCounter = 0
    
    public init() {
        self.socketPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".terminalmcp")
            .appendingPathComponent("server.sock")
    }
    
    public func start() async throws {
        print("Terminal server starting...")
        
        // Ensure directory exists
        let directory = socketPath.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        
        // Remove existing socket file if it exists
        if FileManager.default.fileExists(atPath: socketPath.path) {
            try FileManager.default.removeItem(at: socketPath)
        }
        
        // Create POSIX Unix domain socket
        let socketFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFd != -1 else {
            throw TerminalServerError.socketCreationFailed(String(cString: strerror(errno)))
        }
        
        // Bind to the socket path
        let socketPathCString = socketPath.path.cString(using: .utf8)!
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        
        guard socketPathCString.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(socketFd)
            throw TerminalServerError.socketPathTooLong
        }
        
        let pathSize = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            socketPathCString.withUnsafeBufferPointer { buffer in
                memcpy(ptr, buffer.baseAddress!, min(buffer.count, pathSize - 1))
            }
        }
        
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(socketFd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        
        guard bindResult == 0 else {
            close(socketFd)
            throw TerminalServerError.bindFailed(String(cString: strerror(errno)))
        }
        
        // Listen for connections
        guard listen(socketFd, SOMAXCONN) == 0 else {
            close(socketFd)
            throw TerminalServerError.listenFailed(String(cString: strerror(errno)))
        }
        
        // Set socket permissions to be user-only
        chmod(socketPath.path, 0o600)
        
        print("Terminal server listening at \(socketPath.path)")
        
        isRunning = true
        
        // Start accepting connections in background
        Task {
            await acceptConnections(socketFd: socketFd)
        }
        
        // Keep the server running
        while isRunning {
            try await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
        }
        
        close(socketFd)
    }
    
    private func acceptConnections(socketFd: Int32) async {
        while isRunning {
            let clientSocket = accept(socketFd, nil, nil)
            if clientSocket != -1 {
                Task {
                    await handlePOSIXConnection(clientSocket: clientSocket)
                }
            } else if errno != EINTR {
                print("Accept failed: \(String(cString: strerror(errno)))")
                break
            }
            
            // Brief yield to avoid busy waiting
            try? await Task.sleep(nanoseconds: 10_000_000) // 10ms
        }
    }
    
    private func handlePOSIXConnection(clientSocket: Int32) async {
        clientCounter += 1
        let clientId = "client-\(clientCounter)"
        
        clients[clientId] = clientSocket
        print("Client \(clientId) connected")
        
        var buffer = ""
        let bufferSize = 4096
        let readBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { readBuffer.deallocate() }
        
        while isRunning {
            let bytesRead = read(clientSocket, readBuffer, bufferSize)
            
            if bytesRead > 0 {
                let data = Data(bytes: readBuffer, count: bytesRead)
                if let string = String(data: data, encoding: .utf8) {
                    buffer += string
                    let lines = buffer.components(separatedBy: "\n")
                    buffer = lines.last ?? ""
                    
                    for line in lines.dropLast() {
                        if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                            await handleMessage(clientId: clientId, clientSocket: clientSocket, line: line)
                        }
                    }
                }
            } else if bytesRead == 0 {
                // Client disconnected
                break
            } else if errno != EINTR {
                print("Read error for client \(clientId): \(String(cString: strerror(errno)))")
                break
            }
        }
        
        close(clientSocket)
        removeClient(clientId)
    }
    
    private func handleMessage(clientId: String, clientSocket: Int32, line: String) async {
        do {
            let data = line.data(using: .utf8) ?? Data()
            let request = try JSONDecoder().decode(ServerRequest.self, from: data)
            
            await processRequest(clientId: clientId, clientSocket: clientSocket, request: request)
        } catch {
            sendError(clientId: clientId, clientSocket: clientSocket, requestId: "unknown", error: "Invalid JSON: \(error)")
        }
    }
    
    private func processRequest(clientId: String, clientSocket: Int32, request: ServerRequest) async {
        let requestId = request.id
        
        do {
            let result: ServerResult
            
            switch request.args {
            case .start(let command, let cwd, let name):
                let sessionId = try await manager.start(command: command, options: (cwd: cwd, name: name))
                
                // Register output handler for this session
                manager.onOutput(sessionId: sessionId) { [weak self] id, data in
                    self?.broadcastEvent(event: .output(sessionId: id, data: data))
                }
                
                // Auto-subscribe the creator to this session
                if sessionSubscribers[sessionId] == nil {
                    sessionSubscribers[sessionId] = Set()
                }
                sessionSubscribers[sessionId]?.insert(clientId)
                
                result = .string(sessionId)
                
            case .stop(let id):
                if let sessionId = id {
                    manager.offOutput(sessionId: sessionId)
                    try await manager.stop(id: sessionId)
                    result = .string("stopped \(sessionId)")
                } else {
                    // Stop all
                    let processes = manager.listProcesses()
                    var count = 0
                    for process in processes {
                        manager.offOutput(sessionId: process.id)
                        try await manager.stop(id: process.id)
                        count += 1
                    }
                    result = .string("stopped \(count) processes")
                }
                
            case .stdin(let id, let data):
                try await manager.sendInput(id: id, data: data)
                result = .string("")
                
            case .stdout(let id, let lines):
                let output = try await manager.getOutput(id: id, lines: lines)
                result = .string(output)
                
            case .stream(let id, let sinceLast, let stripAnsi):
                let output = try await manager.getStream(id: id, options: (sinceLast: sinceLast, stripAnsi: stripAnsi))
                result = .string(output)
                
            case .list:
                let processes = manager.listProcesses()
                let lines = processes.map { "\($0.id) \($0.running ? "running" : "stopped") \($0.cwd) \($0.command)" }
                result = .string(lines.joined(separator: "\n"))
                
            case .termSize(let id):
                let size = try manager.getTerminalSize(id: id)
                result = .termSizeResult(TermSizeResult(rows: size.rows, cols: size.cols, scrollbackLines: size.scrollbackLines))
                
            case .attach(let id):
                guard let process = manager.getProcess(id: id) else {
                    throw TerminalError.processNotFound(id)
                }
                
                // Subscribe client to this session
                if sessionSubscribers[id] == nil {
                    sessionSubscribers[id] = Set()
                }
                sessionSubscribers[id]?.insert(clientId)
                
                // Send initial terminal state
                result = .attachResult(AttachResult(
                    cols: process.terminal.cols,
                    rows: process.terminal.rows,
                    rawOutput: process.rawOutput
                ))
                
            case .resize(let id, let cols, let rows):
                try manager.resizeTerminal(id: id, cols: cols, rows: rows)
                
                // Broadcast resize to other clients
                broadcastEvent(event: .resize(sessionId: id, cols: cols, rows: rows))
                result = .string("")
                
            case .detach(let id):
                sessionSubscribers[id]?.remove(clientId)
                result = .string("detached")
                
            case .killServer:
                result = .string("shutting down")
                sendResponse(clientId: clientId, clientSocket: clientSocket, requestId: requestId, result: result)
                await shutdown()
                return
                
            case .version:
                result = .string(serverVersion)
            }
            
            sendResponse(clientId: clientId, clientSocket: clientSocket, requestId: requestId, result: result)
            
        } catch {
            sendError(clientId: clientId, clientSocket: clientSocket, requestId: requestId, error: error.localizedDescription)
        }
    }
    
    private func sendResponse(clientId: String, clientSocket: Int32, requestId: String, result: ServerResult) {
        let response = ServerResponse(id: requestId, result: result, error: nil)
        
        do {
            let data = try JSONEncoder().encode(response)
            let message = data + "\n".data(using: .utf8)!
            
            _ = write(clientSocket, message.withUnsafeBytes { $0.baseAddress! }, message.count)
        } catch {
            print("Failed to encode response: \(error)")
        }
    }
    
    private func sendError(clientId: String, clientSocket: Int32, requestId: String, error: String) {
        let response = ServerResponse(id: requestId, result: nil, error: error)
        
        do {
            let data = try JSONEncoder().encode(response)
            let message = data + "\n".data(using: .utf8)!
            
            _ = write(clientSocket, message.withUnsafeBytes { $0.baseAddress! }, message.count)
        } catch {
            print("Failed to encode error response: \(error)")
        }
    }
    
    private func broadcastEvent(event: ServerEvent) {
        let sessionId: String
        
        switch event {
        case .output(let id, _):
            sessionId = id
        case .resize(let id, _, _):
            sessionId = id
        case .exit(let id, _):
            sessionId = id
        }
        
        guard let subscribers = sessionSubscribers[sessionId] else {
            return
        }
        
        let eventMessage = ServerEventMessage(event: event)
        
        do {
            let data = try JSONEncoder().encode(eventMessage)
            let message = data + "\n".data(using: .utf8)!
            
            for clientId in subscribers {
                if let clientSocket = clients[clientId] {
                    _ = write(clientSocket, message.withUnsafeBytes { $0.baseAddress! }, message.count)
                }
            }
        } catch {
            print("Failed to encode event: \(error)")
        }
    }
    
    private func removeClient(_ clientId: String) {
        clients.removeValue(forKey: clientId)
        
        // Remove client from all session subscriptions
        for (sessionId, subscribers) in sessionSubscribers {
            sessionSubscribers[sessionId] = subscribers.subtracting([clientId])
        }
        
        print("Client \(clientId) disconnected")
    }
    
    public func shutdown() async {
        print("Shutting down terminal server...")
        isRunning = false
        
        // Stop all processes
        try? await manager.stopAll()
        
        // Close all client connections
        for clientSocket in clients.values {
            close(clientSocket)
        }
        clients.removeAll()
        
        // Remove the socket file
        if FileManager.default.fileExists(atPath: socketPath.path) {
            try? FileManager.default.removeItem(at: socketPath)
        }
    }
}

public enum TerminalServerError: LocalizedError {
    case socketCreationFailed(String)
    case socketPathTooLong
    case bindFailed(String)
    case listenFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .socketCreationFailed(let reason):
            return "Failed to create socket: \(reason)"
        case .socketPathTooLong:
            return "Socket path is too long"
        case .bindFailed(let reason):
            return "Failed to bind socket: \(reason)"
        case .listenFailed(let reason):
            return "Failed to listen on socket: \(reason)"
        }
    }
}

private let serverVersion = "1.0.0" // Will be read from Bundle or package info
