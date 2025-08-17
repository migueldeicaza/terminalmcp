import Foundation

public struct KeyParser {
    
    // Key mappings for special keys with :: prefix
    private static let specialKeys: [String: String] = [
        // Basic keys
        "Enter": "\r",
        "Tab": "\t",
        "Space": " ",
        "Escape": "\u{001b}",
        "BSpace": "\u{007f}",
        "Backspace": "\u{007f}",
        "Delete": "\u{001b}[3~",
        "Insert": "\u{001b}[2~",
        
        // Arrow keys
        "Up": "\u{001b}[A",
        "Down": "\u{001b}[B",
        "Right": "\u{001b}[C",
        "Left": "\u{001b}[D",
        
        // Navigation
        "Home": "\u{001b}[H",
        "End": "\u{001b}[F",
        "PageUp": "\u{001b}[5~",
        "PageDown": "\u{001b}[6~",
        
        // Function keys
        "F1": "\u{001b}OP",
        "F2": "\u{001b}OQ",
        "F3": "\u{001b}OR",
        "F4": "\u{001b}OS",
        "F5": "\u{001b}[15~",
        "F6": "\u{001b}[17~",
        "F7": "\u{001b}[18~",
        "F8": "\u{001b}[19~",
        "F9": "\u{001b}[20~",
        "F10": "\u{001b}[21~",
        "F11": "\u{001b}[23~",
        "F12": "\u{001b}[24~"
    ]
    
    /// Parse input arguments that may contain special key sequences
    /// Arguments starting with "::" are treated as special keys
    public static func parse(_ args: [String]) -> String {
        var result = ""
        
        for arg in args {
            if arg.hasPrefix("::") {
                let keyName = String(arg.dropFirst(2))
                
                if let keySequence = parseSpecialKey(keyName) {
                    result += keySequence
                } else {
                    // If not a recognized special key, treat as literal text
                    result += arg
                }
            } else {
                result += arg
            }
        }
        
        return result
    }
    
    /// Parse a special key name (without the :: prefix) into its escape sequence
    private static func parseSpecialKey(_ keyName: String) -> String? {
        // Direct lookup first
        if let sequence = specialKeys[keyName] {
            return sequence
        }
        
        // Handle control keys (C-x, Ctrl-x, ^x)
        if keyName.hasPrefix("C-") || keyName.hasPrefix("Ctrl-") || keyName.hasPrefix("^") {
            let controlChar: String
            if keyName.hasPrefix("C-") {
                controlChar = String(keyName.dropFirst(2))
            } else if keyName.hasPrefix("Ctrl-") {
                controlChar = String(keyName.dropFirst(5))
            } else { // ^
                controlChar = String(keyName.dropFirst(1))
            }
            
            return parseControlKey(controlChar)
        }
        
        // Handle meta/alt keys (M-x, Alt-x)
        if keyName.hasPrefix("M-") || keyName.hasPrefix("Alt-") {
            let metaChar: String
            if keyName.hasPrefix("M-") {
                metaChar = String(keyName.dropFirst(2))
            } else { // Alt-
                metaChar = String(keyName.dropFirst(4))
            }
            
            if let char = metaChar.first, metaChar.count == 1 {
                return "\u{001b}\(char)"
            }
        }
        
        return nil
    }
    
    /// Convert a control key to its ASCII control code
    private static func parseControlKey(_ char: String) -> String? {
        guard let firstChar = char.first, char.count == 1 else {
            return nil
        }
        
        let upperChar = firstChar.uppercased().first!
        let asciiValue = upperChar.asciiValue!
        
        // Control codes are A-Z mapped to 1-26
        if asciiValue >= 65 && asciiValue <= 90 { // A-Z
            let controlCode = asciiValue - 64 // A=1, B=2, ..., Z=26
            return String(Character(UnicodeScalar(controlCode)))
        }
        
        // Special control characters
        switch upperChar {
        case "@":
            return "\u{0000}" // Ctrl+@
        case "[":
            return "\u{001b}" // Ctrl+[ (ESC)
        case "\\":
            return "\u{001c}" // Ctrl+\
        case "]":
            return "\u{001d}" // Ctrl+]
        case "^":
            return "\u{001e}" // Ctrl+^
        case "_":
            return "\u{001f}" // Ctrl+_
        default:
            return nil
        }
    }
}

// MARK: - Input Builder Helper

/// Helper function to build input strings from a sequence of keys and text
public func buildInput(_ parts: String...) -> String {
    return KeyParser.parse(parts)
}