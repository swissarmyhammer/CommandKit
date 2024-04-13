@testable import CommandKit
import Foundation
import XCTest

struct TestCommand: Command {
    var message = "test"
}

struct FunCommand: UndoableCommand {
    var undoCommand: Command {
        UndoFunCommand(message: message)
    }

    var message = "fun"
}

struct UndoFunCommand: Command {
    let message: String
}

final class CommandKitTests: XCTestCase {
    func testHandler() async throws {
        // given a command processor
        let processor = CommandProcessor()

        var message = ""

        // when we register a handler for a command
        let sink = processor.handle(TestCommand.self).sink {
            message = $0.message
        }
        // the the command is handled
        await processor.post(TestCommand())
        await processor.finish()
        await sink.drainStop()

        XCTAssertEqual(message, "test")
    }

    func testMultipleHandlers() async throws {
        // given a command processor
        let processor = CommandProcessor()

        var messages: [String] = []

        // when we register handlers
        let test = processor.handle(TestCommand.self).sink {
            messages.append($0.message)
        }
        let fun = processor.handle(FunCommand.self).sink {
            messages.append($0.message)
        }
        // the the command is handled
        await processor.post(TestCommand())
        await processor.post(FunCommand())
        await processor.finish()
        await test.drainStop()
        await fun.drainStop()

        XCTAssertTrue(messages.contains(where: { $0 == "test" }))
        XCTAssertTrue(messages.contains(where: { $0 == "fun" }))
    }

    func testUndo() async throws {
        // given a command processor
        let processor = CommandProcessor()
        // and an UndoManager
        processor.undoManager = UndoManager()

        var messages: [String] = []

        // when we register handlers
        let doer = processor.handle(FunCommand.self).sink {
            messages.append($0.message)
        }
        let undo = processor.handle(UndoFunCommand.self).sink { cmd in
            messages.removeAll(where: { $0 == cmd.message })
        }
        // the the command is handled
        await processor.post(FunCommand())
        // spin away for asynch handling
        while messages.count < 1 {
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertTrue(messages.contains(where: { $0 == "fun" }), "was \(messages)")
        // and then we undo
        processor.undoManager?.undo()
        // spin away for asynch handling
        while messages.count > 0 {
            try await Task.sleep(for: .seconds(1))
        }
        // then the command is undone
        XCTAssertFalse(messages.contains(where: { $0 == "fun" }))
    }
}
