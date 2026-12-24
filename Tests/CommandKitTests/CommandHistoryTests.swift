@testable import CommandKit
import Foundation
import Testing

/// A word list edited by commands, standing in for a document.
@MainActor
private final class Document {
    let processor = CommandProcessor()
    let undoManager = UndoManager()
    var words: [String]

    init(words: [String] = []) {
        self.words = words
        processor.undoManager = undoManager
        FunCommand.on(processor) { [unowned self] in self.words.append($0.command.message) }
        UndoFunCommand.on(processor) { [unowned self] context in
            self.words.removeAll { $0 == context.command.message }
        }
    }

    func add(_ words: String...) async throws {
        for word in words { try await FunCommand(message: word).perform(on: processor) }
    }

    /// Undo or redo, and wait for the reversing command to be handled.
    func settle(_ action: () -> Void) async {
        let handled = processor.subscribe()
        action()
        for await _ in handled { break }
    }

    func undo() async { await settle(undoManager.undo) }
    func redo() async { await settle(undoManager.redo) }

    /// Save, quit and open again.
    func reopened() throws -> Document {
        let data = try JSONEncoder().encode(processor.history())
        let copy = Document(words: words)
        try copy.processor.restore(JSONDecoder().decode(CommandHistory.self, from: data))
        return copy
    }
}

@MainActor
@Suite("CommandHistory")
struct CommandHistoryTests {
    /// The two documents below undo one event at a time, as a person would.
    private func document(_ words: String...) async throws -> Document {
        let document = Document()
        document.undoManager.groupsByEvent = false
        for word in words { try await document.add(word) }
        return document
    }

    private func reopen(_ document: Document) throws -> Document {
        let copy = try document.reopened()
        copy.undoManager.groupsByEvent = false
        return copy
    }

    @Test("undo works, in order, after reopening")
    func undoAfterReopening() async throws {
        let copy = try await reopen(document("a", "b", "c"))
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
        let original = try await document("a", "b", "c")
        await original.undo()
        await original.undo()
        let copy = try reopen(original)
        #expect(copy.words == ["a"])
        await copy.redo()
        #expect(copy.words == ["a", "b"])
        await copy.redo()
        #expect(copy.words == ["a", "b", "c"])
        #expect(!copy.undoManager.canRedo)
    }

    @Test("reopening changes nothing that would be saved again")
    func stable() async throws {
        let original = try await document("a", "b", "c")
        await original.undo()
        #expect(try reopen(original).processor.history() == original.processor.history())
    }

    @Test("a new command after an undo forgets the redo")
    func newFuture() async throws {
        let original = try await document("a", "b")
        await original.undo()
        try await original.add("c")
        let copy = try reopen(original)
        #expect(!copy.undoManager.canRedo)
        await copy.undo()
        #expect(copy.words == ["a"])
    }

    @Test("emptying the undo manager empties the history")
    func emptied() async throws {
        let original = try await document("a", "b")
        original.undoManager.removeAllActions()
        try await original.add("c")
        #expect(try original.processor.history().done.count == 1)
    }

    @Test("a command this app does not know is an error that changes nothing")
    func unknown() async throws {
        let saved = try await document("a").processor.history()
        let stranger = CommandProcessor()
        let undoManager = UndoManager()
        stranger.undoManager = undoManager
        #expect(throws: TypeNamedCodec.Errors.self) { try stranger.restore(saved) }
        #expect(!undoManager.canUndo)
    }
}
