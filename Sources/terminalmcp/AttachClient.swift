import Foundation
import Darwin

public class AttachClient {
    private let client = TerminalClient()
    private var originalTermios: termios?
    
    public init() {}
    
    public func attach(sessionId: String) async throws {
        // Get session info first
        let response = try await client.request(.attach(id: sessionId))
        
        print("Attaching to session '\(sessionId)'(\(response)) Press Ctrl+B to detach.")
        
        // Set up raw terminal mode
        try setupRawMode()
        
        defer {
            restoreTerminalMode()
        }
        
        // Handle input in a separate task
        let inputTask = Task {
            try await handleInput(sessionId: sessionId)
        }
        
        // Handle output in a separate task
        let outputTask = Task {
            try await handleOutput(sessionId: sessionId)
        }
        
        // Wait for either task to complete (likely the input task when user detaches)
        _ = try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await inputTask.value }
            group.addTask { try await outputTask.value }
            
            // Return when first task completes
            try await group.next()
            group.cancelAll()
        }
        
        print("\nDetached from session '\(sessionId)'")
    }
    
    private func setupRawMode() throws {
        var term = termios()
        
        // Get current terminal attributes
        if tcgetattr(STDIN_FILENO, &term) != 0 {
            throw AttachError.terminalSetupFailed("Failed to get terminal attributes")
        }
        
        // Save original settings
        originalTermios = term
        
        // Set raw mode
        term.c_lflag &= ~UInt(ICANON | ECHO | ISIG)
        term.c_iflag &= ~UInt(ICRNL | IXON)
        term.c_oflag &= ~UInt(OPOST)
        term.c_cc.16 = 1  // VMIN
        term.c_cc.17 = 0  // VTIME
        
        if tcsetattr(STDIN_FILENO, TCSANOW, &term) != 0 {
            throw AttachError.terminalSetupFailed("Failed to set raw mode")
        }
    }
    
    private func restoreTerminalMode() {
        guard let original = originalTermios else { return }
        
        var term = original
        tcsetattr(STDIN_FILENO, TCSANOW, &term)
    }
    
    private func handleInput(sessionId: String) async throws {
        let stdin = FileHandle.standardInput
        
        while true {
            // Read one character at a time
            let data = stdin.availableData
            if data.isEmpty {
                try await Task.sleep(nanoseconds: 10_000_000) // 10ms
                continue
            }
            
            guard let string = String(data: data, encoding: .utf8) else {
                continue
            }
            
            // Check for Ctrl+B (ASCII 2) to detach
            if string.unicodeScalars.first?.value == 2 {
                let r = try await client.request(.detach(id: sessionId))
                fputs(r, stderr)
                break
            }
            
            // Send input to the session
            let r = try await client.request(.stdin(id: sessionId, data: string))
            fputs(r, stderr)
        }
    }
    
    private func handleOutput(sessionId: String) async throws {
        // Register for real-time output events
        await withCheckedContinuation { continuation in
            client.registerEventHandler(event: "output") { event in
                if case .output(let eventSessionId, let data) = event, eventSessionId == sessionId {
                    print(data, terminator: "")
                    fflush(stdout)
                }
            }
            
            client.registerEventHandler(event: "exit") { event in
                if case .exit(let eventSessionId, let exitCode) = event, eventSessionId == sessionId {
                    print("\n[Process exited with code \(exitCode)]")
                    continuation.resume()
                }
            }
            
            // Get initial output to catch up
            Task {
                do {
                    let initialOutput = try await client.request(.stream(id: sessionId, sinceLast: false, stripAnsi: false))
                    if !initialOutput.isEmpty {
                        print(initialOutput, terminator: "")
                        fflush(stdout)
                    }
                } catch {
                    // Ignore initial output errors
                }
            }
        }
    }
}

// MARK: - Errors

public enum AttachError: LocalizedError {
    case terminalSetupFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .terminalSetupFailed(let message):
            return "Terminal setup failed: \(message)"
        }
    }
}
