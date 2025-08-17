import Foundation
import ArgumentParser


struct TerminalMCP: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "terminalmcp",
        abstract: "Centralized terminal session manager with MCP server support",
        discussion: """
        Let AI agents control interactive command-line tools like a human would.
        
        terminalcp enables AI agents to spawn and interact with any CLI tool in real-time - 
        from debuggers like LLDB and GDB to other AI coding assistants. Think of it as 
        Playwright for the terminal: your agent can start processes, send keystrokes, 
        read output, and maintain full interactive sessions with tools that normally 
        require human input.
        """,
        subcommands: [
            ListCommand.self,
            StartCommand.self,
            StopCommand.self,
            AttachCommand.self,
            StdoutCommand.self,
            StreamCommand.self,
            StdinCommand.self,
            ResizeCommand.self,
            TermSizeCommand.self,
            VersionCommand.self,
            KillServerCommand.self
        ]
    )
    
    @Flag(name: .long, help: "Run as MCP server on stdio")
    var mcp = false
    
    @Flag(name: .long, help: "Run as terminal server daemon")
    var server = false
    
    func run() async throws {
        if mcp {
            let mcpServer = MCPServer()
            try await mcpServer.run()
        } else if server {
            let terminalServer = TerminalServer()
            try await terminalServer.start()
        } else {
            // Show help if no subcommand provided
            print(TerminalMCP.helpMessage())
        }
    }
}

// MARK: - Subcommands

struct ListCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List all active sessions",
        aliases: ["ls"]
    )
    
    mutating func run() async throws {
        let client = TerminalClient()
        do {
            let response = try await client.request(.list)
            let lines = response.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            
            if lines.isEmpty {
                print("No active sessions")
            } else {
                for line in lines {
                    let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
                    if parts.count >= 4 {
                        let id = parts[0]
                        let status = parts[1]
                        let cwd = parts[2]
                        let command = parts[3]
                        
                        print("  \(id)")
                        print("    Status: \(status)")
                        print("    CWD: \(cwd)")
                        print("    Command: \(command)")
                        print()
                    }
                }
            }
        } catch {
            if error.localizedDescription.contains("No server running") {
                print("No active sessions")
            } else {
                throw error
            }
        }
    }
}

struct StartCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "start",
        abstract: "Start a new named session"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    @Argument(parsing: .remaining, help: "Command to execute")
    var command: [String]
    
    mutating func run() async throws {
        guard !command.isEmpty else {
            throw ValidationError("Command is required")
        }
        
        let client = TerminalClient()
        let commandString = command.joined(separator: " ")
        let response = try await client.request(.start(command: commandString, cwd: nil, name: sessionId))
        print("Started session: \(response)")
    }
}

struct StopCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stop",
        abstract: "Stop session(s) (all if no id given)"
    )
    
    @Argument(help: "Session identifier (optional)")
    var sessionId: String?
    
    mutating func run() async throws {
        let client = TerminalClient()
        let response = try await client.request(.stop(id: sessionId))
        print(response)
    }
}

struct AttachCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "attach",
        abstract: "Attach to a session interactively"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    mutating func run() async throws {
        let client = AttachClient()
        try await client.attach(sessionId: sessionId)
    }
}

struct StdoutCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stdout",
        abstract: "Get terminal output (rendered view)"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    @Argument(help: "Number of lines to retrieve")
    var lines: Int?
    
    mutating func run() async throws {
        let client = TerminalClient()
        let response = try await client.request(.stdout(id: sessionId, lines: lines))
        print(response, terminator: "")
    }
}

struct StreamCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stream",
        abstract: "Get raw output stream"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    @Flag(name: .long, help: "Only show new output")
    var sinceLast = false
    
    @Flag(name: .long, help: "Keep ANSI codes")
    var withAnsi = false
    
    mutating func run() async throws {
        let client = TerminalClient()
        let response = try await client.request(.stream(id: sessionId, sinceLast: sinceLast, stripAnsi: !withAnsi))
        print(response, terminator: "")
    }
}

struct StdinCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stdin",
        abstract: "Send input to a session"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    @Argument(parsing: .remaining, help: "Text and special keys to send")
    var input: [String]
    
    mutating func run() async throws {
        guard !input.isEmpty else {
            print("""
            Usage: terminalcp stdin <id> <text> [text] ...
            
            Use :: prefix for special keys:
              terminalcp stdin session "hello world" ::Enter
              terminalcp stdin session hello ::Space world ::Enter
              terminalcp stdin session "echo test" ::Left ::Left ::Left "hi " ::Enter
              terminalcp stdin session ::C-c "echo done" ::Enter
            
            Special keys: ::Up, ::Down, ::Left, ::Right, ::Enter, ::Tab, ::Space
                          ::Home, ::End, ::PageUp, ::PageDown, ::Insert, ::Delete
                          ::F1-F12, ::BSpace, ::C-<key>, ::M-<key>, ::^<key>
            """)
            throw ExitCode.failure
        }
        
        let client = TerminalClient()
        let data = parseKeyInput(input)
        let response = try await client.request(.stdin(id: sessionId, data: data))
	print(response)
    }
}

struct ResizeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "resize",
        abstract: "Resize terminal dimensions"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    @Argument(help: "Number of columns")
    var cols: Int
    
    @Argument(help: "Number of rows")
    var rows: Int
    
    mutating func run() async throws {
        let client = TerminalClient()
        let response = try await client.request(.resize(id: sessionId, cols: cols, rows: rows))
        print("Terminal resized: \(response)")
    }
}

struct TermSizeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "term-size",
        abstract: "Get terminal size"
    )
    
    @Argument(help: "Session identifier")
    var sessionId: String
    
    mutating func run() async throws {
        let client = TerminalClient()
        let response = try await client.request(.termSize(id: sessionId))
        print(response)
    }
}

struct VersionCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "version",
        abstract: "Show client and server versions"
    )
    
    mutating func run() async throws {
        let client = TerminalClient()
        do {
            let serverVersion = try await client.request(.version)
            print("Server version: \(serverVersion)")
            print("Client version: \(clientVersion)")
        } catch {
            print("Failed to get server version: \(error.localizedDescription)")
            print("Client version: \(clientVersion)")
            throw ExitCode.failure
        }
    }
}

struct KillServerCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "kill-server",
        abstract: "Shutdown the terminal server"
    )
    
    mutating func run() async throws {
        let socketPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".terminalmcp")
            .appendingPathComponent("server.sock")
        
        guard FileManager.default.fileExists(atPath: socketPath.path) else {
            print("No server running")
            throw ExitCode.failure
        }
        
        let client = TerminalClient()
        let response = try await client.request(.killServer)
        print("Server killed \(response)")
    }
}

// MARK: - Helper Functions

private let clientVersion = "1.0.0" // Will be read from Bundle or package info

private func parseKeyInput(_ args: [String]) -> String {
    return KeyParser.parse(args)
}

@main
struct CLI {
   static func main() async {
      await TerminalMCP.main()
   }
}
