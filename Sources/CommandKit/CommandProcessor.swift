import AsyncAlgorithms
import Foundation
import Observation
import os
import Tagged

/// Implement this delegate to dynamically attach callbacks to a ``CommandProcessor``.
public protocol CommandProcessorDelegate {
    /// Called with every command processed encoded to a data buffer.
    ///
    /// Use this to forward commands to a network transport system.
    func commandMessage(_ data: Data) -> Void
}

/// Coordinates the processing of your ``Command`` types.
///
/// ``Command`` instances are routed to ``CommandHandler`` instance that maintain a list
/// of closures to invoke on each command.
///
/// The ``main`` command processor is likely what you need, it works implicitly with convenient
/// ``Command/on(file:line:_:_:)`` and ``Command/post(file:line:disableUndo:)`` methods.
///
/// If you want additional, isolated, parallel processing, you can create a new ``CommandProcessor``
/// and use that specific instance for ``Command/on(file:line:_:_:)`` and ``Command/postTo(_:file:line:disableUndo:)``.
///
/// Setting the ``undoManager`` and implementing ``UndoableCommand`` on your ``Command``
/// types connects SwiftUI undo support and redo support. All you need to do is define a buddy command
/// for your original command that reverses the action, and then handle it.
public class CommandProcessor {
    /// The main command processor, a singleton for convenient use in SwiftUI and RealityKit.
    public static let main = CommandProcessor()

    public typealias ID = Tagged<CommandProcessor, UUID>
    /// Each CommandProcessor has a unique identifier to allow identification in multiprocess use cases.
    public let id: ID

    /// Command processor is a really great place to hang a LOT of logging, so it has its own named logger.
    private let logger: Logger

    init(id: ID = .init()) {
        logger = Logger(subsystem: "CommandKit", category: "\(id)")
        self.id = id
        invoker = .init()
    }

    // MARK: command invocation

    private actor Invoker {
        /// Perform all action in this isolated actor as a virtual 'queue'.
        func invoke(commandProcessor: CommandProcessor, header: CommandHeader, command: Command) async {
            // forward to handler multimethods
            if let handler = commandProcessor.handlers[command.typeName] {
                await handler.invoke(commandProcessor, header, command)
            }
            // forwarding to stream style subscriptions
            for subscription in commandProcessor.messageSubscriptions {
                do {
                    try await subscription.enqueue(.init(commandTypeName: command.typeName, commandData: commandProcessor.codec.encode(command), commandHeader: header))
                } catch {
                    commandProcessor.logger.error("\(command.visualTag) failed to encode \(command.typeName) from \(header.commandSource)")
                }
            }
        }
    }

    private let invoker: Invoker

    // MARK: commands as messages

    /// Codecs for sending commands over networks.
    let codec = TypeNamedCodec()

    private var messageSubscriptions: [CommandMessageChannel] = []

    /// Subscribe to a sequence of messages, one for each ``Command`` going this this ``CommandProcessor``.
    public func subscribe() -> CommandMessageChannel {
        let subscription = CommandMessageChannel(codec)
        messageSubscriptions.append(subscription)
        return subscription
    }

    // MARK: command handlers

    /// Keep track of all handler channels.
    private var handlers: [TypeNamed.TypeName: HandlesCommands] = [:]

    /// Access the ``CommandHandler`` for a given ``Command`` and use it to attach handling closures.
    ///
    /// This returns immediately. Hang on to the return value if you with to cancel this command in the future.
    ///
    /// - Parameters:
    ///     - forType: the `.Self` for a given command that will be in this channel
    ///
    /// - Returns: a ``CommandHandler`` specified to the given type
    subscript<CommandType: Command>(
        _ forType: CommandType.Type
    ) -> CommandHandler<CommandType> {
        // register with the codec now that we know a type
        codec.register(forType)
        if let handler = handlers[forType.typeName] {
            return handler as! CommandHandler<CommandType>
        } else {
            let handler = CommandHandler<CommandType>(self)
            handlers[forType.typeName] = handler
            return handler
        }
    }

    /// Post a new command to process, allowing all handlers a chance to act.
    ///
    /// Posting a command is one way from the caller and returns immediately. The actual command
    /// handling execution is asynchonously handled by each ``CommandHandler`` that has been installled
    /// via ``handle(_:)``.
    ///
    /// Undo support works via a `command` and a paired reversing `undoCommand`.  This integrates with the
    /// Foundation supplied `UndoManager` via the ``undoManager`` property -- which you need to set
    /// in order for undo support to work.
    ///
    /// - Parameters:
    ///     - command: the data to drive a single unit of work
    ///     - undoCommand: the data to reverse the work done by `command`
    func post<CommandType: Command>(_ command: CommandType,
                                    disableUndo: Bool = false,
                                    file: String = #file,
                                    line: UInt32 = #line)
    {
        // hand off to the asynch version
        Task {
            await post(command, disableUndo: disableUndo, file: file, line: line)
        }
    }

    /// Async version of ``post(_:undoCommand:)-9sq0n``.
    ///
    /// This will return after the `command` is actually invoked.
    func post<CommandType: Command>(_ command: CommandType,
                                    disableUndo: Bool = false,
                                    file: String = #file,
                                    line: UInt32 = #line) async
    {
        if disableUndo {
            await invoker.invoke(commandProcessor: self, header: .init(postedTo: id, file: file, line: line, disableUndo: disableUndo), command: command)
        } else {
            await wrapUndo(header: .init(postedTo: id, file: file, line: line, disableUndo: disableUndo), command: command)
        }
    }

    /// A command coming in over the network.
    func forward<CommandType: Command>(command: CommandType, header: CommandHeader) async {
        if header.disableUndo {
            await invoker.invoke(commandProcessor: self, header: header, command: command)
        } else {
            await wrapUndo(header: header, command: command)
        }
    }

    // MARK: undo logic

    /// Connect to a Foundation UndoManager to enable undo support.
    ///
    /// When `nil`, undo is disabled. You can use this to temporatily switch off undo support for
    /// batch processing.
    public var undoManager: UndoManager?

    /// Enqueue a single command, handing it off to each installed handler queue.
    ///
    /// This does not return until the ``Command`` is submitted to each potential ``CommandHandler``.
    private func wrapUndo<CommandType: Command>(header: CommandHeader, command: CommandType) async {
        // here is actual undo
        if let undoable = (command as? any UndoableCommand) {
            DispatchQueue.main.sync {
                // undo in a group so we get a nice atomic undo
                undoManager?.beginUndoGrouping()
                undoManager?.registerUndo(withTarget: self) { commandProcessor in
                    // this is the 'redo' which re-runs the original command
                    if let redoable = undoable.undoCommand as? any UndoableCommand {
                        commandProcessor.undoManager?.registerUndo(withTarget: commandProcessor) { commandProcessor in
                            Task {
                                // carry along the same debugging information
                                await commandProcessor.invoker.invoke(
                                    commandProcessor: commandProcessor,
                                    header: header,
                                    command: redoable.undoCommand
                                )
                            }
                        }
                    }
                    // queue up undo processing
                    Task {
                        // carry along the same debugging information
                        await commandProcessor.invoker.invoke(
                            commandProcessor: commandProcessor,
                            header: header,
                            command: undoable.undoCommand
                        )
                    }
                }
                undoManager?.endUndoGrouping()
            }
        }
        // queue up the initial 'do'
        await invoker.invoke(commandProcessor: self, header: header, command: command)
    }
}
