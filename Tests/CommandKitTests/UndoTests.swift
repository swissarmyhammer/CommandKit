@testable import CommandKit
import Foundation
import Testing

/// The ways a caller hands a command to a processor.
enum Delivery: String, CaseIterable, Sendable {
    case post, invoke, perform

    @MainActor
    func deliver(_ command: some Command, to processor: CommandProcessor, disableUndo: Bool = false) async throws {
        switch self {
        case .post:
            command.postTo(processor, disableUndo: disableUndo)
            await processor.settle()
        case .invoke:
            await command.invokeOn(processor, disableUndo: disableUndo)
        case .perform:
            try await command.perform(on: processor)
        }
    }
}

@MainActor
@Suite("Undo", .timeLimit(.minutes(1)))
struct UndoTests {
    let document = Document()

    @Test("every way of delivering an undoable command makes one undo step", arguments: Delivery.allCases)
    func oneStep(_ delivery: Delivery) async throws {
        try await delivery.deliver(FunCommand(message: "a"), to: document.processor)
        await document.undo()
        #expect(document.words.isEmpty)
        #expect(!document.undoManager.canUndo)
    }

    @Test("a command delivered with undo disabled makes no undo step", arguments: [Delivery.post, .invoke])
    func disabled(_ delivery: Delivery) async throws {
        try await delivery.deliver(FunCommand(message: "a"), to: document.processor, disableUndo: true)
        #expect(document.words == ["a"])
        #expect(!document.undoManager.canUndo)
    }

    @Test("a command that is not undoable makes no undo step")
    func notUndoable() async {
        TestCommand.on(document.processor) { _ in }
        await TestCommand().invokeOn(document.processor)
        #expect(!document.undoManager.canUndo)
    }

    @Test("with no undo manager, commands still run and nothing is undoable")
    func noUndoManager() async throws {
        document.processor.undoManager = nil
        try await document.add("a")
        #expect(document.words == ["a"])
        #expect(!document.undoManager.canUndo)
    }

    @Test("undo walks back one command at a time, and redo walks forward again", arguments: [1, 3, 10])
    func walk(count: Int) async throws {
        let words = (0 ..< count).map { "\($0)" }
        for word in words { try await document.add(word) }
        for undone in 1 ... count {
            await document.undo()
            #expect(document.words == Array(words.dropLast(undone)))
        }
        #expect(!document.undoManager.canUndo)
        for redone in 1 ... count {
            await document.redo()
            #expect(document.words == Array(words.prefix(redone)))
        }
        #expect(!document.undoManager.canRedo)
    }

    @Test("undo and redo, over and over, land in the same place")
    func backAndForth() async throws {
        try await document.add("a", "b")
        for _ in 0 ..< 5 {
            await document.undo()
            await document.redo()
        }
        #expect(document.words == ["a", "b"])
        await document.undo()
        await document.undo()
        #expect(document.words.isEmpty)
    }

    @Test("a new command after an undo clears the redo stack")
    func newFuture() async throws {
        try await document.add("a", "b")
        await document.undo()
        #expect(document.undoManager.canRedo)
        try await document.add("c")
        #expect(!document.undoManager.canRedo)
        #expect(document.words == ["a", "c"])
    }

    @Test("an undo that cannot come back leaves nothing to redo")
    func oneWay() async throws {
        let recorder = Recorder()
        OneWayCommand.on(document.processor) { _ in recorder.messages.append("went") }
        TestCommand.on(document.processor) { recorder.messages.append($0.command.message) }
        try await OneWayCommand().perform(on: document.processor)
        await document.undo()
        #expect(recorder.messages == ["went", "one way back"])
        #expect(!document.undoManager.canRedo)
    }

    @Test("undo keeps no more steps than the undo manager allows")
    func levelsOfUndo() async throws {
        document.undoManager.levelsOfUndo = 2
        try await document.add("a", "b", "c")
        await document.undo()
        await document.undo()
        #expect(document.words == ["a"])
        #expect(!document.undoManager.canUndo)
    }

    @Test("undo is registered only once every handler succeeds", arguments: 0 ..< 3)
    func everyHandlerMustSucceed(failing: Int) async {
        let recorder = Recorder()
        for handler in 0 ..< 3 {
            FunCommand.on(document.processor) { _ in
                recorder.messages.append("\(handler)")
                if handler == failing { throw Refused(number: handler) }
            }
        }
        await #expect(throws: Refused(number: failing)) { try await document.add("a") }
        #expect(recorder.messages == ["0", "1", "2"])
        #expect(!document.undoManager.canUndo)
    }

    @Test("a failed command leaves the steps before it undoable", arguments: Delivery.allCases)
    func failureKeepsEarlierSteps(_ delivery: Delivery) async throws {
        try await document.add("a")
        FunCommand.on(document.processor) { if $0.command.message == "b" { throw Refused() } }
        try? await delivery.deliver(FunCommand(message: "b"), to: document.processor)
        await document.undo()
        #expect(document.words == ["b"])
        #expect(!document.undoManager.canUndo)
    }

    /// Refuse to undo, or to redo, while `refusing` is on.
    private func refuse(undo: Bool, while refusing: Switch) {
        if undo {
            UndoFunCommand.on(document.processor) { _ in if refusing.isOn { throw Refused() } }
        } else {
            FunCommand.on(document.processor) { _ in if refusing.isOn { throw Refused() } }
        }
    }

    @Test("an undo that fails moves nothing, and can be tried again")
    func failedUndo() async throws {
        let refusing = Switch()
        refuse(undo: true, while: refusing)
        try await document.add("a", "b")
        await document.undo()
        let saved = try document.processor.history()

        refusing.isOn = true
        let failures = document.processor.failures()
        await document.undo()
        #expect(try #require(await first(failures)).command is UndoFunCommand)
        #expect(document.undoManager.canUndo)
        #expect(document.undoManager.canRedo, "b, undone before, is still there to redo")
        #expect(try document.processor.history() == saved)

        refusing.isOn = false
        await document.undo()
        #expect(document.words.isEmpty)
        #expect(!document.undoManager.canUndo)
        await document.redo()
        await document.redo()
        #expect(document.words == ["a", "b"])
    }

    @Test("a redo that fails moves nothing, and can be tried again")
    func failedRedo() async throws {
        let refusing = Switch()
        try await document.add("a", "b")
        refuse(undo: false, while: refusing)
        await document.undo()
        await document.undo()
        await document.redo()
        let saved = try document.processor.history()

        refusing.isOn = true
        let failures = document.processor.failures()
        await document.redo()
        #expect(try #require(await first(failures)).command is FunCommand)
        #expect(document.undoManager.canRedo)
        #expect(document.undoManager.canUndo, "a, redone before, is still there to undo")
        #expect(try document.processor.history() == saved)

        refusing.isOn = false
        await document.redo()
        #expect(!document.undoManager.canRedo)
        #expect(try document.processor.history().done.count == 2)
    }

    @Test("an undo that cannot come back, and fails, stays undoable")
    func failedOneWay() async throws {
        OneWayCommand.on(document.processor) { _ in }
        let refusing = Switch(true)
        TestCommand.on(document.processor) { _ in if refusing.isOn { throw Refused() } }
        try await OneWayCommand().perform(on: document.processor)
        await document.undo()
        #expect(document.undoManager.canUndo)
        #expect(!document.undoManager.canRedo)
        refusing.isOn = false
        await document.undo()
        #expect(!document.undoManager.canUndo)
    }
}
