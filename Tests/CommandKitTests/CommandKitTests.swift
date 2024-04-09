@testable import CommandKit
import XCTest

struct TestCommand: Command {
    var id = UUID()
    var message = "test"
}

struct FunCommand: Command {
    var id = UUID()
    var message = "fun"
}

final class CommandKitTests: XCTestCase {
    func testHandler() async throws {
        // given a command processor
        let processor = CommandProcessor()

        var message = ""

        // when we register a handler for a command
        processor.handle(TestCommand.self) {
            message = $0.message
        }
        // the the command is handled
        await processor.enqueue(TestCommand())
        await processor.drainStop()

        XCTAssertEqual(message, "test")
    }

    func testMultipleHandlers() async throws {
        // given a command processor
        let processor = CommandProcessor()

        var messages: [String] = []

        // when we register handlers
        processor.handle(TestCommand.self) {
            messages.append($0.message)
        }
        processor.handle(FunCommand.self) {
            messages.append($0.message)
        }
        // the the command is handled
        await processor.enqueue(TestCommand())
        await processor.enqueue(FunCommand())
        await processor.drainStop()

        XCTAssertTrue(messages.contains(where: { $0 == "test" }))
        XCTAssertTrue(messages.contains(where: { $0 == "fun" }))
    }
}
