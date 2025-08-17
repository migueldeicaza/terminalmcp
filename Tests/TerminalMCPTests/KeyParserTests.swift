import XCTest
@testable import terminalmcp

final class KeyParserTests: XCTestCase {
    
    // MARK: - Special Keys Tests
    
    func testArrowKeys() {
        XCTAssertEqual(KeyParser.parse(["::Up"]), "\u{001b}[A")
        XCTAssertEqual(KeyParser.parse(["::Down"]), "\u{001b}[B")
        XCTAssertEqual(KeyParser.parse(["::Left"]), "\u{001b}[D")
        XCTAssertEqual(KeyParser.parse(["::Right"]), "\u{001b}[C")
    }
    
    func testNavigationKeys() {
        XCTAssertEqual(KeyParser.parse(["::Home"]), "\u{001b}[H")
        XCTAssertEqual(KeyParser.parse(["::End"]), "\u{001b}[F")
        XCTAssertEqual(KeyParser.parse(["::PageUp"]), "\u{001b}[5~")
        XCTAssertEqual(KeyParser.parse(["::PageDown"]), "\u{001b}[6~")
    }
    
    func testEditingKeys() {
        XCTAssertEqual(KeyParser.parse(["::Insert"]), "\u{001b}[2~")
        XCTAssertEqual(KeyParser.parse(["::Delete"]), "\u{001b}[3~")
    }
    
    func testSpecialCharacters() {
        XCTAssertEqual(KeyParser.parse(["::Enter"]), "\r")
        XCTAssertEqual(KeyParser.parse(["::Tab"]), "\t")
        XCTAssertEqual(KeyParser.parse(["::Space"]), " ")
        XCTAssertEqual(KeyParser.parse(["::Escape"]), "\u{001b}")
        XCTAssertEqual(KeyParser.parse(["::BSpace"]), "\u{007f}")
        XCTAssertEqual(KeyParser.parse(["::Backspace"]), "\u{007f}")
    }
    
    func testFunctionKeys() {
        XCTAssertEqual(KeyParser.parse(["::F1"]), "\u{001b}OP")
        XCTAssertEqual(KeyParser.parse(["::F2"]), "\u{001b}OQ")
        XCTAssertEqual(KeyParser.parse(["::F3"]), "\u{001b}OR")
        XCTAssertEqual(KeyParser.parse(["::F4"]), "\u{001b}OS")
        XCTAssertEqual(KeyParser.parse(["::F5"]), "\u{001b}[15~")
        XCTAssertEqual(KeyParser.parse(["::F10"]), "\u{001b}[21~")
        XCTAssertEqual(KeyParser.parse(["::F12"]), "\u{001b}[24~")
    }
    
    // MARK: - Control Keys Tests
    
    func testControlKeys() {
        XCTAssertEqual(KeyParser.parse(["::C-c"]), "\u{0003}")
        XCTAssertEqual(KeyParser.parse(["::C-d"]), "\u{0004}")
        XCTAssertEqual(KeyParser.parse(["::C-z"]), "\u{001a}")
        XCTAssertEqual(KeyParser.parse(["::Ctrl-c"]), "\u{0003}")
        XCTAssertEqual(KeyParser.parse(["::^c"]), "\u{0003}")
    }
    
    func testControlKeysCaseInsensitive() {
        XCTAssertEqual(KeyParser.parse(["::C-C"]), "\u{0003}")
        XCTAssertEqual(KeyParser.parse(["::c-c"]), "\u{0003}")
        XCTAssertEqual(KeyParser.parse(["::^C"]), "\u{0003}")
    }
    
    func testControlKeyRange() {
        XCTAssertEqual(KeyParser.parse(["::C-a"]), "\u{0001}")
        XCTAssertEqual(KeyParser.parse(["::C-z"]), "\u{001a}")
        XCTAssertEqual(KeyParser.parse(["::C-@"]), "\u{0000}")
        XCTAssertEqual(KeyParser.parse(["::C-["]), "\u{001b}")
    }
    
    // MARK: - Meta/Alt Keys Tests
    
    func testMetaKeys() {
        XCTAssertEqual(KeyParser.parse(["::M-x"]), "\u{001b}x")
        XCTAssertEqual(KeyParser.parse(["::M-a"]), "\u{001b}a")
        XCTAssertEqual(KeyParser.parse(["::Alt-x"]), "\u{001b}x")
        XCTAssertEqual(KeyParser.parse(["::Alt-Z"]), "\u{001b}Z")
    }
    
    func testMetaKeysCaseInsensitive() {
        XCTAssertEqual(KeyParser.parse(["::m-x"]), "\u{001b}x")
        XCTAssertEqual(KeyParser.parse(["::M-X"]), "\u{001b}X")
        XCTAssertEqual(KeyParser.parse(["::alt-a"]), "\u{001b}a")
    }
    
    // MARK: - Mixed Input Tests
    
    func testPlainText() {
        XCTAssertEqual(KeyParser.parse(["hello"]), "hello")
        XCTAssertEqual(KeyParser.parse(["hello", "world"]), "helloworld")
        XCTAssertEqual(KeyParser.parse(["a", "b", "c"]), "abc")
    }
    
    func testMixedTextAndKeys() {
        XCTAssertEqual(KeyParser.parse(["hello", "::Tab", "world"]), "hello\tworld")
        XCTAssertEqual(KeyParser.parse(["::C-a", "test", "::C-e"]), "\u{0001}test\u{0005}")
    }
    
    func testComplexSequence() {
        let input = ["echo hello", "::C-a", "::C-k", "echo world", "::Enter"]
        let expected = "echo hello\u{0001}\u{000b}echo world\r"
        XCTAssertEqual(KeyParser.parse(input), expected)
    }
    
    func testArrowKeyNavigation() {
        let input = ["echo test", "::Left", "::Left", "::Left", "::Left", "hi ", "::End"]
        let expected = "echo test\u{001b}[D\u{001b}[D\u{001b}[D\u{001b}[Dhi \u{001b}[F"
        XCTAssertEqual(KeyParser.parse(input), expected)
    }
    
    func testVimLikeCommands() {
        let input = ["::Escape", ":wq", "::Enter"]
        let expected = "\u{001b}:wq\r"
        XCTAssertEqual(KeyParser.parse(input), expected)
    }
    
    func testInterruptSequence() {
        let input = ["npm start", "::Enter", "::C-c", "echo done", "::Enter"]
        let expected = "npm start\r\u{0003}echo done\r"
        XCTAssertEqual(KeyParser.parse(input), expected)
    }
    
    // MARK: - Edge Cases Tests
    
    func testEmptyInput() {
        XCTAssertEqual(KeyParser.parse([]), "")
        XCTAssertEqual(KeyParser.parse([""]), "")
        XCTAssertEqual(KeyParser.parse(["", "", ""]), "")
    }
    
    func testUnknownSpecialKeys() {
        // Unknown keys should be treated as literal text
        XCTAssertEqual(KeyParser.parse(["::UnknownKey"]), "::UnknownKey")
        XCTAssertEqual(KeyParser.parse(["::NotAKey"]), "::NotAKey")
    }
    
    func testMalformedKeys() {
        XCTAssertEqual(KeyParser.parse(["::C-"]), "::C-")
        XCTAssertEqual(KeyParser.parse(["::M-"]), "::M-")
        XCTAssertEqual(KeyParser.parse(["::"]), "::")
    }
    
    func testLiteralColonColon() {
        // If it doesn't start with ::, it should be treated as literal
        XCTAssertEqual(KeyParser.parse(["hello::world"]), "hello::world")
        XCTAssertEqual(KeyParser.parse(["::notakey", "text"]), "::notakeytext")
    }
    
    // MARK: - buildInput Helper Tests
    
    func testBuildInputHelper() {
        XCTAssertEqual(buildInput("hello", "::Tab", "world"), "hello\tworld")
        XCTAssertEqual(buildInput("::C-c"), "\u{0003}")
        XCTAssertEqual(buildInput("echo", "::Space", "test", "::Enter"), "echo test\r")
    }
}