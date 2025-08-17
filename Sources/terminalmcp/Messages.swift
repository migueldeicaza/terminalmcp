import Foundation

// MARK: - Request Arguments

public enum TerminalAction: Codable {
    case start(command: String, cwd: String?, name: String?)
    case stop(id: String?)
    case stdin(id: String, data: String)
    case stdout(id: String, lines: Int?)
    case stream(id: String, sinceLast: Bool?, stripAnsi: Bool?)
    case termSize(id: String)
    case resize(id: String, cols: Int, rows: Int)
    case attach(id: String)
    case detach(id: String)
    case list
    case killServer
    case version
    
    enum CodingKeys: String, CodingKey {
        case action
        case command
        case cwd
        case name
        case id
        case data
        case lines
        case sinceLast = "since_last"
        case stripAnsi = "strip_ansi"
        case cols
        case rows
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let action = try container.decode(String.self, forKey: .action)
        
        switch action {
        case "start":
            let command = try container.decode(String.self, forKey: .command)
            let cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
            let name = try container.decodeIfPresent(String.self, forKey: .name)
            self = .start(command: command, cwd: cwd, name: name)
            
        case "stop":
            let id = try container.decodeIfPresent(String.self, forKey: .id)
            self = .stop(id: id)
            
        case "stdin":
            let id = try container.decode(String.self, forKey: .id)
            let data = try container.decode(String.self, forKey: .data)
            self = .stdin(id: id, data: data)
            
        case "stdout":
            let id = try container.decode(String.self, forKey: .id)
            let lines = try container.decodeIfPresent(Int.self, forKey: .lines)
            self = .stdout(id: id, lines: lines)
            
        case "stream":
            let id = try container.decode(String.self, forKey: .id)
            let sinceLast = try container.decodeIfPresent(Bool.self, forKey: .sinceLast)
            let stripAnsi = try container.decodeIfPresent(Bool.self, forKey: .stripAnsi)
            self = .stream(id: id, sinceLast: sinceLast, stripAnsi: stripAnsi)
            
        case "term-size":
            let id = try container.decode(String.self, forKey: .id)
            self = .termSize(id: id)
            
        case "resize":
            let id = try container.decode(String.self, forKey: .id)
            let cols = try container.decode(Int.self, forKey: .cols)
            let rows = try container.decode(Int.self, forKey: .rows)
            self = .resize(id: id, cols: cols, rows: rows)
            
        case "attach":
            let id = try container.decode(String.self, forKey: .id)
            self = .attach(id: id)
            
        case "detach":
            let id = try container.decode(String.self, forKey: .id)
            self = .detach(id: id)
            
        case "list":
            self = .list
            
        case "kill-server":
            self = .killServer
            
        case "version":
            self = .version
            
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown action: \(action)")
            )
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        switch self {
        case .start(let command, let cwd, let name):
            try container.encode("start", forKey: .action)
            try container.encode(command, forKey: .command)
            try container.encodeIfPresent(cwd, forKey: .cwd)
            try container.encodeIfPresent(name, forKey: .name)
            
        case .stop(let id):
            try container.encode("stop", forKey: .action)
            try container.encodeIfPresent(id, forKey: .id)
            
        case .stdin(let id, let data):
            try container.encode("stdin", forKey: .action)
            try container.encode(id, forKey: .id)
            try container.encode(data, forKey: .data)
            
        case .stdout(let id, let lines):
            try container.encode("stdout", forKey: .action)
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(lines, forKey: .lines)
            
        case .stream(let id, let sinceLast, let stripAnsi):
            try container.encode("stream", forKey: .action)
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(sinceLast, forKey: .sinceLast)
            try container.encodeIfPresent(stripAnsi, forKey: .stripAnsi)
            
        case .termSize(let id):
            try container.encode("term-size", forKey: .action)
            try container.encode(id, forKey: .id)
            
        case .resize(let id, let cols, let rows):
            try container.encode("resize", forKey: .action)
            try container.encode(id, forKey: .id)
            try container.encode(cols, forKey: .cols)
            try container.encode(rows, forKey: .rows)
            
        case .attach(let id):
            try container.encode("attach", forKey: .action)
            try container.encode(id, forKey: .id)
            
        case .detach(let id):
            try container.encode("detach", forKey: .action)
            try container.encode(id, forKey: .id)
            
        case .list:
            try container.encode("list", forKey: .action)
            
        case .killServer:
            try container.encode("kill-server", forKey: .action)
            
        case .version:
            try container.encode("version", forKey: .action)
        }
    }
}

// MARK: - Result Types

public struct AttachResult: Codable {
    public let cols: Int
    public let rows: Int
    public let rawOutput: String?
}

public struct TermSizeResult: Codable {
    public let rows: Int
    public let cols: Int
    public let scrollbackLines: Int
    
    enum CodingKeys: String, CodingKey {
        case rows
        case cols
        case scrollbackLines = "scrollback_lines"
    }
}

// MARK: - Server Protocol Messages

public struct ServerRequest: Codable {
    public let id: String
    public let type: String
    public let args: TerminalAction
    
    public init(id: String, args: TerminalAction) {
        self.id = id
        self.type = "request"
        self.args = args
    }
}

public enum ServerResult: Codable {
    case string(String)
    case attachResult(AttachResult)
    case termSizeResult(TermSizeResult)
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        
        if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let attachResult = try? container.decode(AttachResult.self) {
            self = .attachResult(attachResult)
        } else if let termSizeResult = try? container.decode(TermSizeResult.self) {
            self = .termSizeResult(termSizeResult)
        } else {
            throw DecodingError.typeMismatch(
                ServerResult.self,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Cannot decode ServerResult"
                )
            )
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        
        switch self {
        case .string(let string):
            try container.encode(string)
        case .attachResult(let result):
            try container.encode(result)
        case .termSizeResult(let result):
            try container.encode(result)
        }
    }
    
    public var stringValue: String {
        switch self {
        case .string(let string):
            return string
        case .attachResult(let result):
            return "cols: \(result.cols), rows: \(result.rows)"
        case .termSizeResult(let result):
            return "\(result.rows) \(result.cols) \(result.scrollbackLines)"
        }
    }
}

public struct ServerResponse: Codable {
    public let id: String
    public let type: String
    public let result: ServerResult?
    public let error: String?
    
    public init(id: String, result: ServerResult?, error: String?) {
        self.id = id
        self.type = "response"
        self.result = result
        self.error = error
    }
}

// MARK: - Events

public enum ServerEvent: Codable {
    case output(sessionId: String, data: String)
    case resize(sessionId: String, cols: Int, rows: Int)
    case exit(sessionId: String, exitCode: Int)
    
    enum CodingKeys: String, CodingKey {
        case event
        case sessionId
        case data
        case cols
        case rows
        case exitCode
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let event = try container.decode(String.self, forKey: .event)
        
        switch event {
        case "output":
            let sessionId = try container.decode(String.self, forKey: .sessionId)
            let data = try container.decode(String.self, forKey: .data)
            self = .output(sessionId: sessionId, data: data)
            
        case "resize":
            let sessionId = try container.decode(String.self, forKey: .sessionId)
            let cols = try container.decode(Int.self, forKey: .cols)
            let rows = try container.decode(Int.self, forKey: .rows)
            self = .resize(sessionId: sessionId, cols: cols, rows: rows)
            
        case "exit":
            let sessionId = try container.decode(String.self, forKey: .sessionId)
            let exitCode = try container.decode(Int.self, forKey: .exitCode)
            self = .exit(sessionId: sessionId, exitCode: exitCode)
            
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown event: \(event)")
            )
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        switch self {
        case .output(let sessionId, let data):
            try container.encode("output", forKey: .event)
            try container.encode(sessionId, forKey: .sessionId)
            try container.encode(data, forKey: .data)
            
        case .resize(let sessionId, let cols, let rows):
            try container.encode("resize", forKey: .event)
            try container.encode(sessionId, forKey: .sessionId)
            try container.encode(cols, forKey: .cols)
            try container.encode(rows, forKey: .rows)
            
        case .exit(let sessionId, let exitCode):
            try container.encode("exit", forKey: .event)
            try container.encode(sessionId, forKey: .sessionId)
            try container.encode(exitCode, forKey: .exitCode)
        }
    }
}

public struct ServerEventMessage: Codable {
    public let type: String
    public let event: ServerEvent
    
    public init(event: ServerEvent) {
        self.type = "event"
        self.event = event
    }
}

public enum ServerMessage: Codable {
    case response(ServerResponse)
    case event(ServerEventMessage)
    
    public init(from decoder: Decoder) throws {
        if let response = try? ServerResponse(from: decoder) {
            self = .response(response)
        } else if let event = try? ServerEventMessage(from: decoder) {
            self = .event(event)
        } else {
            throw DecodingError.typeMismatch(
                ServerMessage.self,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Cannot decode ServerMessage"
                )
            )
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .response(let response):
            try response.encode(to: encoder)
        case .event(let event):
            try event.encode(to: encoder)
        }
    }
}

// MARK: - Request Factory

private var requestCounter = 0

public func createRequest(_ action: TerminalAction) -> ServerRequest {
    requestCounter += 1
    return ServerRequest(id: "req-\(requestCounter)", args: action)
}