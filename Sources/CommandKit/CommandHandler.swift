
import AsyncAlgorithms
import Foundation

/// Provides the ability to be cancelled.
public protocol Cancellable {
    /// Ask for cancellation at the next available opportunity.
    func cancel()
   
    /// Await all pending work completion, and then become inactive.
    func drainStop() async
}

public protocol CommandHandler: Cancellable, Identifiable, Hashable, AnyObject {
    /// Return true if it is possible to handle the passed command.
    func handles(_ command: any Command) -> Bool

    /// Process the passed command. This is where you 'do the work'.
    func process(_ command: any Command) async
    
}

extension CommandHandler {
    static func == (lhs: any CommandHandler, rhs: any CommandHandler) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Provides the actual *doing* for a ``Command``.
///
/// You create a ``CommandHandler``  by passing a closure to ``CommandProcessor.handle``.
internal actor ActiveCommandHandler<CommandType: Command>: CommandHandler {
    static func == (lhs: ActiveCommandHandler<CommandType>, rhs: ActiveCommandHandler<CommandType>) -> Bool {
        lhs.id == rhs.id
    }
    
    /// Each handler has individual identification.
    public let id = UUID()

    private let onCancel: (_: ActiveCommandHandler) -> Void
    private let runLoop: Task<(), Never>
    private let channel: AsyncChannel<CommandType>

    internal init(_ closure: @escaping (_: CommandType) async -> Void, _ onCancel: @escaping (_: ActiveCommandHandler) -> Void) {
        // callback -- up to the CommandProcessor
        self.onCancel = onCancel
        // handler specific channel routes commands to the closure
        let channel = AsyncChannel<CommandType>()
        // this task is the async do-er that pumps commands off the channel and actually handles them
        self.runLoop = Task {
            for await command in channel {
                await closure(command)
            }
        }
        self.channel = channel
    }

    /// Queue up a command into this handler.
    internal func process(_ command: any Command) async {
        if let cmd = command as? CommandType {
            await channel.send(cmd)
        }
    }

    /// Does this handler handle a specific command?
    internal nonisolated func handles(_ command: any Command) -> Bool {
        if let _ = command as? CommandType {
            return true
        } else {
            return false
        }
    }

    /// When you cancel, this ``CommandHandler`` will asynchronously:
    /// - finish any pending command processing
    /// - clean up
    /// - no longer execute its closure for future ``Command`` instances
    public nonisolated func cancel() {
        onCancel(self)
        channel.finish()
    }
    
    public func drainStop() async {
        onCancel(self)
        channel.finish()
        let _ = await runLoop.result
    }
}
