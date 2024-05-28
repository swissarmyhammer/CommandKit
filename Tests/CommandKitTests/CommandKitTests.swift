@testable import CommandKit
import Foundation
import XCTest

struct TestCommand: Command, Equatable {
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
    func testMessages() async throws {
        // given a command processor
        let processor = CommandProcessor()
        // and post a command
        let posted = TestCommand()
        // a bit later, so we can subscribe
        Task {
            try? await Task.sleep(for: .seconds(1))
            posted.postTo(processor)
        }
        // then the command was heard
        for await message in processor.subscribe() {
            let heard = try message.asCommand(processor.codec)
            XCTAssertEqual(posted, heard as! TestCommand)
            // only need one
            return
        }
    }

    func testMainHandler() async throws {
        // given the main command processor
        
        // when we register a handler for a command
        var message = ""
        TestCommand.on() {
            message = $0.command.message
        }
        

        // when a command is invoked on the default processor
        await TestCommand().invoke()

        // this it was processed
        XCTAssertEqual(message, "test")
    }

    func testHandler() async throws {
        // given a command processor
        let processor = CommandProcessor()

        var message = ""

        // when we register a handler for a command
        TestCommand.on(processor) {
            message = $0.command.message
        }
        // the the command is handled
        await TestCommand().invokeOn(processor)

        XCTAssertEqual(message, "test")
    }

    func testMultipleHandlers() async throws {
        // given a command processor
        let processor = CommandProcessor()

        var messages: [String] = []

        // when we register handlers
        TestCommand.on(processor) {
            messages.append($0.command.message)
        }
        FunCommand.on(processor) {
            messages.append($0.command.message)
        }
        // the the command is handled
        await TestCommand().invokeOn(processor)
        await FunCommand().invokeOn(processor)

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
        FunCommand.on(processor) {
            messages.append($0.command.message)
        }
        UndoFunCommand.on(processor) { ctx in
            messages.removeAll(where: { $0 == ctx.command.message })
        }
        // the the command is handled
        await FunCommand().invokeOn(processor)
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
    
    func testOriginOnly() async throws {
        // given a command processor
        let processor = CommandProcessor()
        // when we register a handler
        var messages: [String] = []
        TestCommand.on(processor) {
            messages.append($0.command.message)
        }
        // and it is origin only
        .originOnly()
        // and we simulate a command from another command processor
        await processor.forward(command: TestCommand(), header: .init(postedTo: CommandProcessor.main.id))
        // then no message is collected
        XCTAssertEqual(messages.count, 0)
    }
    
    func testRemoveOnly() async throws {
        // given a command processor
        let processor = CommandProcessor()
        // when we register a handler
        var messages: [String] = []
        TestCommand.on(processor) {
            messages.append($0.command.message)
        }
        // and it is remote only
        .remoteOnly()
        // and we invoke it on the same processor
        await TestCommand().invokeOn(processor)
        // then no message is collected
        XCTAssertEqual(messages.count, 0)
    }
}
