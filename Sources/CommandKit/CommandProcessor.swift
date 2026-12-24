import Foundation
import os
import Tagged

/// Coordinates the processing of your ``Command`` types.
///
/// ``Command`` instances are routed to a ``CommandHandler`` per command type, which runs every
/// closure installed with ``Command/on(file:line:_:_:)``.
///
/// The ``main`` command processor is likely what you need, it works implicitly with the convenient
/// ``Command/on(file:line:_:_:)`` and ``Command/post(file:line:disableUndo:)`` methods.
///
/// ## Ordering
///
/// Everything runs on the main actor, which is where SwiftUI and RealityKit live.
/// - ``Command/post(file:line:disableUndo:)`` returns immediately and enqueues the command.
///   Posted commands are processed one at a time, strictly in the order they were posted.
/// - ``Command/invoke(file:line:disableUndo:)`` processes right now and returns when every handler is done.
///   It is safe to `invoke` from inside a handler.
///
/// ## Undo
///
/// Set ``undoManager`` and adopt ``UndoableCommand``: you define a buddy command that reverses
/// the original, handle it, and undo and redo simply work. A command that fails leaves no undo step,
/// and an undo or redo that fails moves nothing: the step stays where it was, ready to try again.
///
/// ## Failure
///
/// Handlers may throw. ``Command/perform(on:file:line:)`` throws the error to its caller, and
/// ``failures()`` reports every failure, including those of posted commands and of undo itself.
/// A command that fails here is never sent to other devices: ``outgoing()`` carries only what succeeded.
@MainActor
public final class CommandProcessor {
    /// The main command processor, a singleton for convenient use in SwiftUI and RealityKit.
    public static let main = CommandProcessor()

    public typealias ID = Tagged<CommandProcessor, UUID>
    /// Each CommandProcessor has a unique identifier to allow identification in multiprocess use cases.
    public nonisolated let id: ID

    /// Codecs for sending commands over networks.
    public nonisolated let codec = TypeNamedCodec()

    /// Connect to a Foundation `UndoManager` to enable undo support.
    ///
    /// When `nil`, undo is disabled. You can use this to temporarily switch off undo support for
    /// batch processing.
    public var undoManager: UndoManager?

    /// What can be undone and redone, kept in step with ``undoManager`` so it can be saved.
    private var steps = UndoSteps()

    /// The ``steps`` the undo manager still holds: anyone may empty it, or swap in another.
    private var heldSteps: UndoSteps {
        guard let undoManager else { return UndoSteps() }
        return UndoSteps(done: undoManager.canUndo ? steps.done : [], undone: undoManager.canRedo ? steps.undone : [])
    }

    /// Command processor is a really great place to hang a LOT of logging, so it has its own named logger.
    private let logger: Logger

    /// Keep track of all handler channels, by command type name.
    private var handlers: [TypeNamed.TypeName: any HandlesCommands] = [:]

    /// Every live ``subscribe()`` stream.
    private let processed = Broadcast<CommandMessage>()

    /// Every live ``outgoing()`` stream.
    private let outbound = Broadcast<CommandMessage>()

    /// Every live ``failures()`` stream.
    private let failed = Broadcast<CommandFailure>()

    /// One unit of posted work, waiting its turn.
    private struct Pending {
        let header: CommandHeader
        let command: any Command
        /// Set when the command undoes or redoes a step.
        var reversal: Reversal?
    }

    /// The step a command undoes, or redoes, so it can go back where it was if the command fails.
    private struct Reversal {
        let step: UndoSteps.Step
        let isUndo: Bool
    }

    /// Posted commands queue up here and are drained in order by ``pump``.
    private let queue: AsyncStream<Pending>.Continuation
    private var pump: Task<Void, Never>?

    public init(id: ID = .init()) {
        self.id = id
        logger = Logger(subsystem: "CommandKit", category: "\(id)")
        let (stream, continuation) = AsyncStream<Pending>.makeStream()
        queue = continuation
        pump = Task { [weak self] in
            for await pending in stream {
                await self?.process(pending.header, pending.command, reversing: pending.reversal)
            }
        }
    }

    /// A processor that goes away ends its queue, so the pump finishes. Its streams end with their broadcasts.
    isolated deinit {
        queue.finish()
    }

    // MARK: command handlers

    /// Access the ``CommandHandler`` for a given ``Command`` and use it to attach handling closures.
    subscript<CommandType: Command>(_ forType: CommandType.Type) -> CommandHandler<CommandType> {
        // register with the codec now that we know a type, so it can arrive over the network
        codec.register(forType)
        if let handler = handlers[forType.typeName] as? CommandHandler<CommandType> {
            return handler
        }
        let handler = CommandHandler<CommandType>()
        handlers[forType.typeName] = handler
        return handler
    }

    // MARK: posting

    /// Post a new command to process. Returns immediately; the command waits its turn in the queue.
    func post(_ command: some Command, disableUndo: Bool = false, file: String = #fileID, line: UInt32 = #line) {
        queue.yield(Pending(header: .init(postedTo: id, file: file, line: line, disableUndo: disableUndo), command: command))
    }

    /// Process a command right now, returning when every handler has run.
    func invoke(_ command: some Command, disableUndo: Bool = false, file: String = #fileID, line: UInt32 = #line) async {
        await process(.init(postedTo: id, file: file, line: line, disableUndo: disableUndo), command)
    }

    /// Process a command right now, throwing the first error any handler throws.
    func perform(_ command: some Command, file: String = #fileID, line: UInt32 = #line) async throws {
        if let error = await process(.init(postedTo: id, file: file, line: line), command).first {
            throw error
        }
    }

    /// A command coming in over the network. Custom transports call this with what they receive.
    ///
    /// Remote commands never register undo here; you undo your own actions, not your friends'.
    public func forward(command: any Command, header: CommandHeader) {
        queue.yield(Pending(header: header, command: command))
    }

    // MARK: commands as messages

    /// Subscribe to a sequence of messages, one for each ``Command`` processed here, local or remote.
    ///
    /// The stream is buffered and never blocks command processing.
    ///
    /// A command that failed is heard too, so a view can show where things stand.
    public func subscribe() -> CommandMessageChannel {
        processed.stream()
    }

    /// Subscribe to what should be sent to other devices: each ``Command`` posted here whose every handler succeeded.
    ///
    /// A command that fails here is never sent, the same rule as undo. Connections send what this yields;
    /// a custom transport should too.
    public func outgoing() -> CommandMessageChannel {
        outbound.stream()
    }

    // MARK: failure

    /// Subscribe to every command that fails here, so you can tell the person what went wrong.
    public func failures() -> AsyncStream<CommandFailure> {
        failed.stream()
    }

    // MARK: processing

    @discardableResult
    private func process(_ header: CommandHeader, _ command: any Command, reversing reversal: Reversal? = nil) async -> [any Error] {
        // forward to handler multimethods
        let errors = await handlers[command.typeName]?.invoke(self, header, command) ?? []
        for error in errors {
            failed.yield(CommandFailure(command: command, header: header, error: error))
        }
        // only what succeeded here can be undone, or sent on
        let succeededHere = errors.isEmpty && header.postedToCommandProcessorID == id
        if succeededHere, !header.disableUndo, let undoable = command as? any UndoableCommand {
            registerUndo(UndoSteps.Step(command: undoable), header: header)
        }
        // an undo or redo that failed did not happen, so its step does not move either
        if !errors.isEmpty, let reversal {
            var repaired = heldSteps
            repaired.failedToReverse(reversal.step, isUndo: reversal.isUndo)
            rebuildUndoManager(from: repaired)
        }
        publish(command, header: header, to: succeededHere ? [processed, outbound] : [processed])
        return errors
    }

    /// Forward to stream style subscriptions.
    private func publish(_ command: any Command, header: CommandHeader, to broadcasts: [Broadcast<CommandMessage>]) {
        let listening = broadcasts.filter { !$0.isEmpty }
        guard !listening.isEmpty else { return }
        do {
            let message = try CommandMessage(commandTypeName: command.typeName, commandData: codec.encode(command), commandHeader: header)
            for broadcast in listening {
                broadcast.yield(message)
            }
        } catch {
            logger.error("\(command.visualTag) failed to encode \(command.typeName)")
        }
    }

    // MARK: undo

    /// Register undo for one step with the ``undoManager``.
    ///
    /// Undo must register its redo *synchronously* inside the undo closure, or the `UndoManager`
    /// would see a brand new action and wipe the redo stack. So the redo is registered right there,
    /// and the reversing command is then posted with undo disabled.
    private func registerUndo(_ step: UndoSteps.Step, header: CommandHeader) {
        guard let undoManager else { return }
        steps = heldSteps
        steps.did(step, limit: undoManager.levelsOfUndo)
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { processor in
            MainActor.assumeIsolated {
                processor.undo(step.command, header: header)
            }
        }
        undoManager.endUndoGrouping()
    }

    private func undo(_ undoable: any UndoableCommand, header: CommandHeader) {
        let reversal = undoable.undoCommand
        let redoable = reversal as? any UndoableCommand
        let isUndo = undoManager?.isUndoing ?? true
        let step = steps.reversed(isUndo: isUndo, canReturn: redoable != nil)
        if let redoable {
            undoManager?.registerUndo(withTarget: self) { processor in
                MainActor.assumeIsolated {
                    processor.undo(redoable, header: header)
                }
            }
        }
        // while rebuilding, the state already reflects this step
        guard !isRebuilding else { return }
        queue.yield(Pending(
            header: .init(postedTo: id, file: header.commandSource.file, line: header.commandSource.line, disableUndo: true),
            command: reversal,
            reversal: step.map { Reversal(step: $0, isUndo: isUndo) }
        ))
    }

    /// True while ``rebuildUndoManager(from:)`` winds the undo manager to where it should be.
    private var isRebuilding = false

    /// Make the ``undoManager`` hold exactly these steps, one undo step per command, without running any.
    ///
    /// Undo actions of other targets stay where they are.
    private func rebuildUndoManager(from rebuilt: UndoSteps) {
        guard let undoManager else { return }
        let groupsByEvent = undoManager.groupsByEvent
        undoManager.groupsByEvent = false
        isRebuilding = true
        defer {
            undoManager.groupsByEvent = groupsByEvent
            isRebuilding = false
        }
        undoManager.removeAllActions(withTarget: self)
        steps = UndoSteps()
        let header = CommandHeader(postedTo: id)
        // the next redo is last, so the oldest undone step is registered last too
        for step in rebuilt.done + rebuilt.undone.reversed() {
            registerUndo(step, header: header)
        }
        for _ in rebuilt.undone {
            undoManager.undo()
        }
    }

    // MARK: saved history

    /// Everything that can be undone and redone right now, ready to save.
    ///
    /// ``subscribe()`` yields after a command's undo step exists, which makes it the moment to save.
    public func history() throws -> CommandHistory {
        let held = heldSteps
        return try CommandHistory(
            done: held.done.map { try CommandHistory.Step($0.command, codec: codec) },
            undone: held.undone.map { try CommandHistory.Step($0.command, codec: codec) }
        )
    }

    /// Fill an empty ``undoManager`` with saved history, without running any commands.
    ///
    /// Install handlers for every command type first, or decoding fails. Nothing changes if it throws.
    public func restore(_ history: CommandHistory) throws {
        guard undoManager != nil else { throw CommandHistory.Errors.noUndoManager }
        try rebuildUndoManager(from: UndoSteps(
            done: history.done.map { try UndoSteps.Step(command: $0.command(codec)) },
            undone: history.undone.map { try UndoSteps.Step(command: $0.command(codec)) }
        ))
    }
}
