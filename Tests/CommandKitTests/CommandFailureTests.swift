@testable import CommandKit
import Foundation
import Testing

private struct Refused: Error, Equatable {}

@MainActor
@Suite("Command failure")
struct CommandFailureTests {
    let processor = CommandProcessor()
    let undoManager = UndoManager()

    init() {
        undoManager.groupsByEvent = false
        processor.undoManager = undoManager
    }

    private func next(_ failures: AsyncStream<CommandFailure>) async -> CommandFailure? {
        for await failure in failures { return failure }
        return nil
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

    @Test("a posted command's failure is reported with the command")
    func reported() async throws {
        let failures = processor.failures()
        FunCommand.on(processor) { _ in throw Refused() }
        FunCommand(message: "posted").postTo(processor)
        let failure = try #require(await next(failures))
        #expect((failure.command as? FunCommand)?.message == "posted")
        #expect(failure.error is Refused)
    }

    @Test("a failing undo, and a failing redo, are reported")
    func undoAndRedo() async throws {
        let failures = processor.failures()
        let recorder = Recorder()
        FunCommand.on(processor) { _ in
            recorder.messages.append("do")
            if recorder.messages.count > 1 { throw Refused() }
        }
        UndoFunCommand.on(processor) { _ in throw Refused() }
        await FunCommand().invokeOn(processor)

        undoManager.undo()
        let undoFailure = try #require(await next(failures))
        #expect(undoFailure.command is UndoFunCommand)

        let redoFailures = processor.failures()
        undoManager.redo()
        let redoFailure = try #require(await next(redoFailures))
        #expect(redoFailure.command is FunCommand)
    }
}
