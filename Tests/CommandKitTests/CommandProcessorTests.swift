@testable import CommandKit
import Foundation
import Testing

struct TestCommand: Command, Equatable {
    var message = "test"
}

struct FunCommand: UndoableCommand {
    var undoCommand: any Command { UndoFunCommand(message: message) }
    var message = "fun"
}

struct UndoFunCommand: UndoableCommand {
    var undoCommand: any Command { FunCommand(message: message) }
    let message: String
}

/// Collects what handlers saw, so tests can assert on it.
@MainActor
final class Recorder {
    var messages: [String] = []
}

@MainActor
@Suite("CommandProcessor")
struct CommandProcessorTests {
    @Test("subscribers hear every processed command")
    func messages() async throws {
        let processor = CommandProcessor()
        let stream = processor.subscribe()
        let posted = TestCommand(message: "hello")
        posted.postTo(processor)
        for await message in stream {
            let heard = try #require(try message.asCommand(processor.codec) as? TestCommand)
            #expect(heard == posted)
            return
        }
    }

    @Test("invoke runs handlers before returning")
    func handler() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages == ["test"])
    }

    @Test("posted commands are processed in posting order")
    func ordering() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        for i in 0 ..< 50 {
            TestCommand(message: "\(i)").postTo(processor)
        }
        // an invoke after the posts runs inline, so drain with a posted sentinel instead
        await confirmation { done in
            TestCommand.on(processor) { if $0.command.message == "end" { done() } }
            TestCommand(message: "end").postTo(processor)
            while !recorder.messages.contains("end") { await Task.yield() }
        }
        #expect(recorder.messages == (0 ..< 50).map { "\($0)" } + ["end"])
    }

    @Test("a handler may invoke another command inline")
    func reentrant() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        FunCommand.on(processor) { _ in await TestCommand(message: "inner").invokeOn(processor) }
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        await FunCommand().invokeOn(processor)
        #expect(recorder.messages == ["inner"])
    }

    @Test("every handler for a type runs")
    func multipleHandlers() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        TestCommand.on(processor) { recorder.messages.append("a:" + $0.command.message) }
        TestCommand.on(processor) { recorder.messages.append("b:" + $0.command.message) }
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages == ["a:test", "b:test"])
    }

    @Test("handlers can be turned off")
    func off() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        let handler = TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        TestCommand.off(processor, handler)
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages.isEmpty)
    }

    @Test("undo then redo")
    func undoRedo() async throws {
        let processor = CommandProcessor()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        processor.undoManager = undoManager
        let recorder = Recorder()
        FunCommand.on(processor) { recorder.messages.append($0.command.message) }
        UndoFunCommand.on(processor) { ctx in recorder.messages.removeAll { $0 == ctx.command.message } }

        await FunCommand().invokeOn(processor)
        #expect(recorder.messages == ["fun"])

        #expect(undoManager.canUndo)
        undoManager.undo()
        while !recorder.messages.isEmpty { await Task.yield() }
        #expect(undoManager.canRedo)

        undoManager.redo()
        while recorder.messages.isEmpty { await Task.yield() }
        #expect(recorder.messages == ["fun"])
    }

    @Test("originOnly skips commands from other devices")
    func originOnly() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
            .originOnly()
        TestCommand.on(processor) { _ in recorder.messages.append("always") }
        processor.forward(command: TestCommand(), header: .init(postedTo: CommandProcessor.ID()))
        while recorder.messages.isEmpty { await Task.yield() }
        #expect(recorder.messages == ["always"])
    }

    @Test("remoteOnly skips commands from this device")
    func remoteOnly() async {
        let processor = CommandProcessor()
        let recorder = Recorder()
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
            .remoteOnly()
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages.isEmpty)
    }

    @Test("remote commands never register local undo")
    func remoteNoUndo() async {
        let processor = CommandProcessor()
        let undoManager = UndoManager()
        processor.undoManager = undoManager
        let recorder = Recorder()
        FunCommand.on(processor) { recorder.messages.append($0.command.message) }
        processor.forward(command: FunCommand(), header: .init(postedTo: CommandProcessor.ID()))
        while recorder.messages.isEmpty { await Task.yield() }
        #expect(!undoManager.canUndo)
    }
}
