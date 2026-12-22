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
/// the original, handle it, and undo and redo simply work.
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

    /// Command processor is a really great place to hang a LOT of logging, so it has its own named logger.
    private let logger: Logger

    /// Keep track of all handler channels, by command type name.
    private var handlers: [TypeNamed.TypeName: any HandlesCommands] = [:]

    /// Every live ``subscribe()`` stream.
    private var subscribers: [UUID: CommandMessageChannel.Continuation] = [:]

    /// One unit of posted work, waiting its turn.
    private struct Pending {
        let header: CommandHeader
        let command: any Command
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
                await self?.process(pending.header, pending.command)
            }
        }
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
    public func subscribe() -> CommandMessageChannel {
        let key = UUID()
        let (stream, continuation) = CommandMessageChannel.makeStream()
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers[key] = nil }
        }
        subscribers[key] = continuation
        return stream
    }

    // MARK: processing

    private func process(_ header: CommandHeader, _ command: any Command) async {
        let isLocal = header.postedToCommandProcessorID == id
        if isLocal && !header.disableUndo {
            registerUndo(for: command, header: header)
        }
        // forward to handler multimethods
        if let handler = handlers[command.typeName] {
            await handler.invoke(self, header, command)
        }
        // forward to stream style subscriptions
        guard !subscribers.isEmpty else { return }
        do {
            let message = try CommandMessage(commandTypeName: command.typeName, commandData: codec.encode(command), commandHeader: header)
            for subscriber in subscribers.values {
                subscriber.yield(message)
            }
        } catch {
            logger.error("\(command.visualTag) failed to encode \(command.typeName)")
        }
    }

    // MARK: undo

    /// Register undo for an ``UndoableCommand`` with the ``undoManager``.
    ///
    /// Undo must register its redo *synchronously* inside the undo closure, or the `UndoManager`
    /// would see a brand new action and wipe the redo stack. So the redo is registered right there,
    /// and the reversing command is then posted with undo disabled.
    private func registerUndo(for command: any Command, header: CommandHeader) {
        guard let undoable = command as? any UndoableCommand, let undoManager else { return }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { processor in
            MainActor.assumeIsolated {
                processor.undo(undoable, header: header)
            }
        }
        undoManager.endUndoGrouping()
    }

    private func undo(_ undoable: any UndoableCommand, header: CommandHeader) {
        let reversal = undoable.undoCommand
        if let redoable = reversal as? any UndoableCommand {
            undoManager?.registerUndo(withTarget: self) { processor in
                MainActor.assumeIsolated {
                    processor.undo(redoable, header: header)
                }
            }
        }
        queue.yield(Pending(header: .init(postedTo: id, file: header.commandSource.file, line: header.commandSource.line, disableUndo: true), command: reversal))
    }
}
