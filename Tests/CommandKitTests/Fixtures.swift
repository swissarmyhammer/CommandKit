@testable import CommandKit
import Foundation
import Testing

// MARK: commands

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

/// Undoes into a command that cannot itself be undone, so there is nothing to redo.
struct OneWayCommand: UndoableCommand {
    var undoCommand: any Command { TestCommand(message: "one way back") }
}

/// JSON has no NaN, so this command can never be encoded.
struct UnencodableCommand: UndoableCommand {
    var value = Double.nan
    var undoCommand: any Command { self }
}

/// What a handler threw, told apart by number.
struct Refused: Error, Equatable {
    var number = 0
}

/// Collects what handlers saw, so tests can assert on it.
@MainActor
final class Recorder {
    var messages: [String] = []
}

/// A switch a test flips while its handlers read it.
@MainActor
final class Switch {
    var isOn: Bool

    init(_ isOn: Bool = false) {
        self.isOn = isOn
    }
}

// MARK: waiting, without polling

/// A marker that queues up behind everything posted before it.
struct Settled: Command {
    var id = UUID()
}

extension CommandProcessor {
    /// Wait for every command posted so far to be handled, the reversals posted by undo and redo included.
    ///
    /// Posted commands are processed first in, first out, so once a marker posted now is handled,
    /// everything ahead of it is too.
    func settle() async {
        let marker = Settled()
        var handler: CommandHandler<Settled>.SingleHandler?
        await withCheckedContinuation { handled in
            handler = Settled.on(self) { if $0.command.id == marker.id { handled.resume() } }
            marker.postTo(self)
        }
        handler?.off()
    }
}

extension CommandProcessor {
    /// Listen, from now on, for this processor to process a command of `type` that came from another device,
    /// the first one that is `wanted`.
    ///
    /// Await the result to wait for it; a test that runs out of time stops waiting.
    func arrival<T: Command>(of _: T.Type, where wanted: @escaping (T) -> Bool = { _ in true }) -> () async -> T? {
        let messages = subscribe()
        return { [id, codec] in
            for await message in messages
                where message.commandTypeName == T.typeName && message.commandHeader.postedToCommandProcessorID != id
            {
                if let command = try? message.asCommand(codec) as? T, wanted(command) { return command }
            }
            return nil
        }
    }
}

/// The first element a stream yields, or `nil` once it ends with none.
func first<Element>(_ stream: AsyncStream<Element>) async -> Element? {
    for await element in stream { return element }
    return nil
}

// MARK: a document

/// A word list edited by commands, standing in for a document.
///
/// It undoes one command at a time, as a person would.
@MainActor
final class Document {
    let processor = CommandProcessor()
    let undoManager = UndoManager()
    var words: [String]

    init(words: [String] = []) {
        self.words = words
        undoManager.groupsByEvent = false
        processor.undoManager = undoManager
        FunCommand.on(processor) { [unowned self] in self.words.append($0.command.message) }
        UndoFunCommand.on(processor) { [unowned self] context in
            self.words.removeAll { $0 == context.command.message }
        }
    }

    /// A document that has had each word added, one undo step each.
    convenience init(adding word: String, _ more: String...) async throws {
        self.init()
        for word in [word] + more { try await add(word) }
    }

    func add(_ words: String...) async throws {
        for word in words { try await FunCommand(message: word).perform(on: processor) }
    }

    /// Undo, and wait for the reversing command to be handled.
    func undo() async {
        undoManager.undo()
        await processor.settle()
    }

    /// Redo, and wait for the command to be handled again.
    func redo() async {
        undoManager.redo()
        await processor.settle()
    }

    /// Save, quit and open again.
    func reopened() throws -> Document {
        let data = try JSONEncoder().encode(processor.history())
        let copy = Document(words: words)
        try copy.processor.restore(JSONDecoder().decode(CommandHistory.self, from: data))
        return copy
    }
}
