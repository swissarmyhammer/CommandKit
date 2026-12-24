@testable import CommandKit
import Foundation
import Testing

@MainActor
@Suite("Command failure")
struct CommandFailureTests {
    let processor = CommandProcessor()
    let undoManager = UndoManager()

    init() {
        undoManager.groupsByEvent = false
        processor.undoManager = undoManager
    }

    @Test("a command that fails leaves no undo step")
    func noUndoStep() async {
        FunCommand.on(processor) { _ in throw Refused() }
        await FunCommand().invokeOn(processor)
        #expect(!undoManager.canUndo)
    }

    @Test("perform throws what the handler threw")
    func performThrows() async {
        FunCommand.on(processor) { _ in throw Refused() }
        await #expect(throws: Refused()) { try await FunCommand().perform(on: processor) }
    }

    @Test("perform registers undo when it succeeds")
    func performUndo() async throws {
        FunCommand.on(processor) { _ in }
        try await FunCommand().perform(on: processor)
        #expect(undoManager.canUndo)
    }

    @Test("one failing handler does not stop the others")
    func othersStillRun() async {
        let recorder = Recorder()
        FunCommand.on(processor) { _ in throw Refused() }
        FunCommand.on(processor) { recorder.messages.append($0.command.message) }
        await FunCommand().invokeOn(processor)
        #expect(recorder.messages == ["fun"])
        #expect(!undoManager.canUndo)
    }

    @Test("perform throws the first failure, and every failure is reported in order")
    func everyFailure() async throws {
        let failures = processor.failures()
        FunCommand.on(processor) { _ in throw Refused(number: 1) }
        FunCommand.on(processor) { _ in }
        FunCommand.on(processor) { _ in throw Refused(number: 2) }
        await #expect(throws: Refused(number: 1)) { try await FunCommand().perform(on: processor) }
        var reported: [Refused] = []
        for await failure in failures {
            try reported.append(#require(failure.error as? Refused))
            if reported.count == 2 { break }
        }
        #expect(reported == [Refused(number: 1), Refused(number: 2)])
    }

    @Test("every failure subscriber hears every failure")
    func everySubscriber() async throws {
        let subscribers = [processor.failures(), processor.failures(), processor.failures()]
        FunCommand.on(processor) { _ in throw Refused(number: 7) }
        await FunCommand().invokeOn(processor)
        for failures in subscribers {
            #expect(try #require(await first(failures)).error as? Refused == Refused(number: 7))
        }
    }

    @Test("a posted command's failure is reported with the command")
    func reported() async throws {
        let failures = processor.failures()
        FunCommand.on(processor) { _ in throw Refused() }
        FunCommand(message: "posted").postTo(processor)
        let failure = try #require(await first(failures))
        #expect((failure.command as? FunCommand)?.message == "posted")
        #expect(failure.error is Refused)
    }

    @Test("a remote command's failure is reported with where it came from")
    func remoteReported() async throws {
        let failures = processor.failures()
        let friend = CommandProcessor.ID()
        FunCommand.on(processor) { _ in throw Refused() }
        processor.forward(command: FunCommand(message: "from a friend"), header: .init(postedTo: friend))
        let failure = try #require(await first(failures))
        #expect(failure.header.postedToCommandProcessorID == friend)
        #expect((failure.command as? FunCommand)?.message == "from a friend")
    }

    @Test("a failing undo, and a failing redo, are reported", arguments: [true, false])
    func reversalReported(undoFails: Bool) async throws {
        let refusing = Switch()
        FunCommand.on(processor) { _ in if refusing.isOn, !undoFails { throw Refused() } }
        UndoFunCommand.on(processor) { _ in if refusing.isOn, undoFails { throw Refused() } }
        await FunCommand().invokeOn(processor)
        if !undoFails {
            undoManager.undo()
            await processor.settle()
        }
        refusing.isOn = true
        let failures = processor.failures()
        undoFails ? undoManager.undo() : undoManager.redo()
        let failure = try #require(await first(failures))
        #expect(undoFails ? failure.command is UndoFunCommand : failure.command is FunCommand)
    }
}
