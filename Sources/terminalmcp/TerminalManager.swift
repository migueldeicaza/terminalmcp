import Foundation
import SwiftTerm

public class WriteQueue {
    private var queue = [() async throws -> Void]()
    private var processing = false
    private let lock = NSLock()
    
    public init() {}
    
    public func enqueue<T>(_ operation: @escaping () async throws -> T) async throws -> T {
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                queue.append {
                    do {
                        let result = try await operation()
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                
                if !processing {
                    processing = true
                    Task {
                        await processQueue()
                    }
                }
            }
        }
    }
    
    public func enqueue(_ operation: @escaping () async throws -> Void) {
        lock.withLock {
            queue.append(operation)
            
            if !processing {
                processing = true
                Task {
                    await processQueue()
                }
            }
        }
    }
    
    public func drain() async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                if queue.isEmpty && !processing {
                    continuation.resume()
                    return
                }
                
                queue.append {
                    continuation.resume()
                }
                
                if !processing {
                    processing = true
                    Task {
                        await processQueue()
                    }
                }
            }
        }
    }
    
    private func processQueue() async {
        while true {
            var operation: (() async throws -> Void)?
            
            lock.withLock {
                if queue.isEmpty {
                    processing = false
                    return
                }
                operation = queue.removeFirst()
            }
            
            if let operation = operation {
                do {
                    try await operation()
                } catch {
                    print("WriteQueue error: \(error)")
                }
            } else {
                break
            }
        }
    }
}


public class ManagedTerminal: TerminalDelegate, LocalProcessDelegate {
    public let id: String
    public let command: String
    public let cwd: String
    public var process: LocalProcess?
    public private(set) var terminal: Terminal!
    public let startedAt: Date
    public var rawOutput: String = ""
    public var lastStreamReadPosition: Int = 0
    public let terminalWriteQueue = WriteQueue()
    public let ptyWriteQueue = WriteQueue()
    public var running: Bool = true
    public var exitCode: Int32?
    private weak var manager: TerminalManager?
    
    public init(id: String, command: String, cwd: String, manager: TerminalManager) {
        self.id = id
        self.command = command
        self.cwd = cwd
        self.manager = manager
        self.startedAt = Date()
        
        // Create and configure the process first
        self.process = LocalProcess(delegate: self)
        
        // Now we can initialize the terminal
        var options = TerminalOptions()
        options.cols = 80
        options.rows = 24
        options.scrollback = 10000
        
        self.terminal = Terminal(delegate: self, options: options)
    }
    
    // MARK: - TerminalDelegate
    
    public func showCursor(source: Terminal) {}
    public func hideCursor(source: Terminal) {}
    public func setTerminalTitle(source: Terminal, title: String) {}
    public func setTerminalIconTitle(source: Terminal, title: String) {}
    public func sizeChanged(source: Terminal) {}
    public func send(source: Terminal, data: ArraySlice<UInt8>) {
        process?.send(data: data)
    }
    public func scrolled(source: Terminal, position: Double) {}
    public func hostCurrentDirectoryUpdated(source: Terminal) {}
    public func mouseModeChanged(source: Terminal) {}
    public func colorChanged(source: Terminal, idx: Int) {}
    public func createImageFromBitmap(source: Terminal, bytes: inout [UInt8], width: Int, height: Int) {}
    
    // MARK: - LocalProcessDelegate
    
    public func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        self.running = false
        self.exitCode = exitCode
        
        let code = exitCode ?? -1
        let exitMsg = "\n[Process exited with code \(code)]\n"
        
        terminalWriteQueue.enqueue {
            self.rawOutput += exitMsg
            self.terminal.feed(buffer: Array(exitMsg.utf8)[...])
        }
        
        manager?.handleExit(sessionId: id, exitCode: Int(code))
    }
    
    public func dataReceived(slice: ArraySlice<UInt8>) {
        let data = String(bytes: slice, encoding: .utf8) ?? ""
        
        terminalWriteQueue.enqueue {
            self.rawOutput += data
            self.terminal.feed(buffer: slice)
        }
        
        manager?.handleOutput(sessionId: id, data: data)
    }
    
    public func getWindowSize() -> winsize {
        return winsize(
            ws_row: UInt16(terminal.rows),
            ws_col: UInt16(terminal.cols),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
    }
}

public class TerminalManager {
    private var processes: [String: ManagedTerminal] = [:]
    private var outputHandlers: [String: (String, String) -> Void] = [:]
    private let lock = NSLock()
    
    public init() {}
    
    /// Start a new process with virtual terminal
    public func start(command: String, options: (cwd: String?, name: String?) = (nil, nil)) async throws -> String {
        let id = options.name ?? "proc-\(UUID().uuidString.prefix(12))"
        
        return try lock.withLock {
            if processes[id] != nil {
                throw TerminalError.sessionExists(id)
            }
            
            let managedTerminal = ManagedTerminal(
                id: id,
                command: command,
                cwd: options.cwd ?? FileManager.default.currentDirectoryPath,
                manager: self
            )
            
            // Set up terminal environment
            var environment = ProcessInfo.processInfo.environment
            environment["TERM"] = "xterm-256color"
            environment["COLORTERM"] = "truecolor"
            environment["FORCE_COLOR"] = "1"
            
            processes[id] = managedTerminal
            
            // Start the process
            let shell = environment["SHELL"] ?? "/bin/bash"
            managedTerminal.process?.startProcess(
                executable: shell,
                args: ["-c", command],
                environment: Array(environment.map { "\($0.key)=\($0.value)" }),
                currentDirectory: managedTerminal.cwd
            )
            
            return id
        }
    }
    
    /// Stop a process
    public func stop(id: String) async throws {
        try lock.withLock {
            guard let managedTerminal = processes[id] else {
                throw TerminalError.processNotFound(id)
            }
            
            managedTerminal.process?.terminate()
            processes.removeValue(forKey: id)
        }
    }
    
    /// Stop all processes
    public func stopAll() async throws {
        let ids = lock.withLock { Array(processes.keys) }
        
        for id in ids {
            try await stop(id: id)
        }
    }
    
    /// Send input to a process
    public func sendInput(id: String, data: String) async throws {
        let managedTerminal = try lock.withLock {
            guard let managedTerminal = processes[id] else {
                throw TerminalError.sessionNotFound(id)
            }
            
            if !managedTerminal.running {
                throw TerminalError.sessionNotRunning(id, managedTerminal.process?.shellPid != nil ? Int(managedTerminal.process!.shellPid) : nil, managedTerminal.exitCode.map(Int.init))
            }
            
            return managedTerminal
        }
        
        // Handle \r specially like the Node.js version
        var buffer = ""
        var i = 0
        
        while i < data.count {
            let index = data.index(data.startIndex, offsetBy: i)
            let char = data[index]
            
            if char == "\r" {
                // Check if next character is \n
                let nextIndex = data.index(after: index)
                if nextIndex < data.endIndex && data[nextIndex] == "\n" {
                    // It's \r\n, keep them together
                    buffer += "\r\n"
                    i += 2
                } else {
                    // It's standalone \r, send buffer then \r separately
                    if !buffer.isEmpty {
                        let bufferCopy = buffer
                        try await managedTerminal.ptyWriteQueue.enqueue {
                            managedTerminal.process?.send(data: Array(bufferCopy.utf8)[...])
                        }
                        buffer = ""
                    }
                    
                    // Send \r separately with delay
                    try await managedTerminal.ptyWriteQueue.enqueue {
                        try await Task.sleep(nanoseconds: 200_000_000) // 200ms
                        managedTerminal.process?.send(data: Array("\r".utf8)[...])
                    }
                    i += 1
                }
            } else {
                buffer.append(char)
                i += 1
            }
        }
        
        // Send remaining buffer
        if !buffer.isEmpty {
            let bufferCopy = buffer
            try await managedTerminal.ptyWriteQueue.enqueue {
                managedTerminal.process?.send(data: Array(bufferCopy.utf8)[...])
            }
        }
        
        await managedTerminal.ptyWriteQueue.drain()
    }
    
    /// Get terminal output (rendered)
    public func getOutput(id: String, lines: Int? = nil) async throws -> String {
        let managedTerminal = try lock.withLock {
            guard let managedTerminal = processes[id] else {
                throw TerminalError.processNotFound(id)
            }
            return managedTerminal
        }
        
        // Ensure terminal writes are complete
        await managedTerminal.terminalWriteQueue.drain()
        
        // let buffer = managedTerminal.terminal.buffer
        var allLines: [String] = []
        
        // Get all lines from the terminal
        for i in 0..<managedTerminal.terminal.rows {
            if let line = managedTerminal.terminal.getLine(row: i) {
                allLines.append(line.translateToString(trimRight: true))
            }
        }
        
        // Remove trailing empty lines
        while !allLines.isEmpty && allLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            allLines.removeLast()
        }
        
        // Apply line limit after removing empty lines
        if let maxLines = lines, allLines.count > maxLines {
            allLines = Array(allLines.suffix(maxLines))
        }
        
        return allLines.joined(separator: "\n")
    }
    
    /// Get raw output stream
    public func getStream(id: String, options: (sinceLast: Bool?, stripAnsi: Bool?) = (nil, nil)) async throws -> String {
        let managedTerminal = try lock.withLock {
            guard let managedTerminal = processes[id] else {
                throw TerminalError.processNotFound(id)
            }
            return managedTerminal
        }
        
        var output: String
        
        if options.sinceLast == true {
            output = String(managedTerminal.rawOutput.dropFirst(managedTerminal.lastStreamReadPosition))
            lock.withLock {
                managedTerminal.lastStreamReadPosition = managedTerminal.rawOutput.count
            }
        } else {
            output = managedTerminal.rawOutput
        }
        
        // Strip ANSI codes by default
        if options.stripAnsi != false && !output.isEmpty {
            output = stripANSISequences(from: output)
        }
        
        return output
    }
    
    /// Get terminal size
    public func getTerminalSize(id: String) throws -> (rows: Int, cols: Int, scrollbackLines: Int) {
        return try lock.withLock {
            guard let managedTerminal = processes[id] else {
                throw TerminalError.processNotFound(id)
            }
            
            return (
                rows: managedTerminal.terminal.rows,
                cols: managedTerminal.terminal.cols,
                scrollbackLines: 10000 // Placeholder since lines property is internal
            )
        }
    }
    
    /// Resize terminal
    public func resizeTerminal(id: String, cols: Int, rows: Int) throws {
        try lock.withLock {
            guard let managedTerminal = processes[id] else {
                throw TerminalError.processNotFound(id)
            }
            
            // Resize the terminal
            managedTerminal.terminal.resize(cols: cols, rows: rows)
        }
    }
    
    /// List all processes
    public func listProcesses() -> [(id: String, command: String, cwd: String, startedAt: String, running: Bool, pid: pid_t?)] {
        return lock.withLock {
            processes.values.map { managedTerminal in
                (
                    id: managedTerminal.id,
                    command: managedTerminal.command,
                    cwd: managedTerminal.cwd,
                    startedAt: ISO8601DateFormatter().string(from: managedTerminal.startedAt),
                    running: managedTerminal.running,
                    pid: managedTerminal.process?.shellPid
                )
            }
        }
    }
    
    /// Get a specific process
    public func getProcess(id: String) -> ManagedTerminal? {
        return lock.withLock {
            processes[id]
        }
    }
    
    /// Register an output handler
    public func onOutput(sessionId: String, handler: @escaping (String, String) -> Void) {
        lock.withLock {
            outputHandlers[sessionId] = handler
        }
    }
    
    /// Unregister an output handler
    public func offOutput(sessionId: String) {
        _ = lock.withLock {
            outputHandlers.removeValue(forKey: sessionId)
        }
    }
    
    // Internal method called by ManagedTerminal
    internal func handleOutput(sessionId: String, data: String) {
        lock.withLock {
            if let handler = outputHandlers[sessionId] {
                handler(sessionId, data)
            }
        }
    }
    
    internal func handleExit(sessionId: String, exitCode: Int) {
        // This is called from ManagedTerminal when the process exits
        // The terminal updates are handled there
    }
}

// MARK: - Errors

public enum TerminalError: LocalizedError {
    case sessionExists(String)
    case processNotFound(String)
    case sessionNotFound(String)
    case sessionNotRunning(String, Int?, Int?)
    
    public var errorDescription: String? {
        switch self {
        case .sessionExists(let id):
            return "Session '\(id)' already exists"
        case .processNotFound(let id):
            return "Process not found: \(id)"
        case .sessionNotFound(let id):
            return "Session not found: \(id)"
        case .sessionNotRunning(let id, let pid, let exitCode):
            return "Session \(id) is not running (pid: \(pid ?? -1), exit code: \(exitCode ?? -1)). Check stdout or stream."
        }
    }
}

// MARK: - ANSI Sequence Stripping

private func stripANSISequences(from input: String) -> String {
    // Basic ANSI escape sequence pattern
    let ansiPattern = #"\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~])"#
    
    do {
        let regex = try NSRegularExpression(pattern: ansiPattern, options: [])
        let range = NSRange(location: 0, length: input.utf16.count)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    } catch {
        // If regex fails, return original string
        return input
    }
}