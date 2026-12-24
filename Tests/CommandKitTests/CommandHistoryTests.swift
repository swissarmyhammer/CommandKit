@testable import CommandKit
import Foundation
import Testing

@MainActor
@Suite("CommandHistory")
struct CommandHistoryTests {
    @Test("undo works, in order, after reopening")
    func undoAfterReopening() async throws {
        let copy = try await Document(adding: "a", "b", "c").reopened()
        #expect(copy.words == ["a", "b", "c"])
        await copy.undo()
        #expect(copy.words == ["a", "b"])
        await copy.undo()
        #expect(copy.words == ["a"])
        await copy.undo()
        #expect(copy.words.isEmpty)
        #expect(!copy.undoManager.canUndo)
    }

    @Test("a place part way back is kept, and redo carries on from it")
    func redoAfterReopening() async throws {
        let original = try await Document(adding: "a", "b", "c")
        await original.undo()
        await original.undo()
        let copy = try original.reopened()
        #expect(copy.words == ["a"])
        await copy.redo()
        #expect(copy.words == ["a", "b"])
        await copy.redo()
        #expect(copy.words == ["a", "b", "c"])
        #expect(!copy.undoManager.canRedo)
    }

    @Test("reopening changes nothing that would be saved again")
    func stable() async throws {
        let original = try await Document(adding: "a", "b", "c")
        await original.undo()
        #expect(try original.reopened().processor.history() == original.processor.history())
    }

    @Test("a new command after an undo forgets the redo")
    func newFuture() async throws {
        let original = try await Document(adding: "a", "b")
        await original.undo()
        try await original.add("c")
        let copy = try original.reopened()
        #expect(!copy.undoManager.canRedo)
        await copy.undo()
        #expect(copy.words == ["a"])
    }

    @Test("emptying the undo manager empties the history")
    func emptied() async throws {
        let original = try await Document(adding: "a", "b")
        original.undoManager.removeAllActions()
        try await original.add("c")
        #expect(try original.processor.history().done.count == 1)
    }

    @Test("emptying the undo manager empties the history at once")
    func emptiedAtOnce() async throws {
        let original = try await Document(adding: "a", "b", "c")
        await original.undo()
        original.undoManager.removeAllActions()
        #expect(try original.processor.history() == CommandHistory(done: [], undone: []))
    }

    @Test("a new undo manager, or none, starts a new history", arguments: [true, false])
    func replacedUndoManager(withNew: Bool) async throws {
        let original = try await Document(adding: "a", "b")
        await original.undo()
        original.processor.undoManager = withNew ? UndoManager() : nil
        #expect(try original.processor.history() == CommandHistory(done: [], undone: []))
    }

    @Test("the history keeps no more than the undo manager does")
    func levelsOfUndo() async throws {
        let document = Document()
        document.undoManager.levelsOfUndo = 2
        try await document.add("a", "b", "c")
        let copy = try document.reopened()
        await copy.undo()
        await copy.undo()
        #expect(copy.words == ["a"])
        #expect(!copy.undoManager.canUndo)
    }

    @Test("an undo that cannot come back is not saved as a redo")
    func oneWay() async throws {
        let document = Document()
        OneWayCommand.on(document.processor) { _ in }
        try await OneWayCommand().perform(on: document.processor)
        await document.undo()
        #expect(!document.undoManager.canRedo)
        #expect(try document.processor.history() == CommandHistory(done: [], undone: []))
    }

    @Test("restoring leaves the undo manager grouping as it found it", arguments: [true, false])
    func grouping(groupsByEvent: Bool) async throws {
        let saved = try await Document(adding: "a", "b").processor.history()
        let copy = Document()
        copy.undoManager.groupsByEvent = groupsByEvent
        try copy.processor.restore(saved)
        #expect(copy.undoManager.groupsByEvent == groupsByEvent)
    }

    @Test("restoring runs no commands")
    func restoringRunsNothing() async throws {
        let original = try await Document(adding: "a", "b", "c")
        await original.undo()
        let copy = try original.reopened()
        await copy.processor.settle()
        #expect(copy.words == ["a", "b"])
    }

    @Test("a command this app does not know is an error that changes nothing")
    func unknown() async throws {
        let saved = try await Document(adding: "a").processor.history()
        let stranger = CommandProcessor()
        let undoManager = UndoManager()
        stranger.undoManager = undoManager
        #expect(throws: TypeNamedCodec.Errors.self) { try stranger.restore(saved) }
        #expect(!undoManager.canUndo)
    }

    @Test("a saved command that this version cannot undo is an error that changes nothing")
    func notUndoable() throws {
        // saved by a version of the app where this command could still be undone
        let step = try JSONDecoder().decode(CommandHistory.Step.self, from: JSONSerialization.data(withJSONObject: [
            "typeName": TestCommand.typeName.rawValue,
            "data": JSONEncoder().encode(TestCommand()).base64EncodedString(),
        ]))
        let stranger = Document()
        TestCommand.on(stranger.processor) { _ in }
        let error = #expect(throws: CommandHistory.Errors.self) {
            try stranger.processor.restore(CommandHistory(done: [step], undone: []))
        }
        guard case let .notUndoable(typeName) = error else {
            Issue.record("expected notUndoable, got \(String(describing: error))")
            return
        }
        #expect(typeName == TestCommand.typeName)
        #expect(!stranger.undoManager.canUndo)
    }

    @Test("there is nowhere to restore to without an undo manager")
    func noUndoManager() async throws {
        let saved = try await Document(adding: "a").processor.history()
        let error = #expect(throws: CommandHistory.Errors.self) { try CommandProcessor().restore(saved) }
        guard case .noUndoManager = error else {
            Issue.record("expected noUndoManager, got \(String(describing: error))")
            return
        }
    }

    @Test("a command that cannot be encoded cannot be saved")
    func unencodable() async throws {
        let document = Document()
        UnencodableCommand.on(document.processor) { _ in }
        try await UnencodableCommand().perform(on: document.processor)
        #expect(throws: TypeNamedCodec.Errors.self) { try document.processor.history() }
    }
}
