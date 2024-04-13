
import AsyncAlgorithms
import Foundation

/// Provides the ability to be cancelled.
public protocol Cancellable {
    /// Ask for cancellation at the next available opportunity.
    func cancel()

    /// Await all pending work completion, and then become inactive.
    func drainStop() async
}

/// Provides the actual *doing* for a ``Command``.
public final class CommandHandler<CommandType: Command>:
    Sendable,
    AsyncSequence,
    Identifiable,
    Hashable {

    public static func == (lhs: CommandHandler<CommandType>, rhs: CommandHandler<CommandType>) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Each handler has individual identification.
    public let id = UUID()

    private let channel: AsyncChannel<CommandType>

    internal init() {
        channel = AsyncChannel<CommandType>()
    }

    /// Queue up a command into this handler.
    internal func enqueue(_ command: CommandType) async {
        await channel.send(command)
    }

    /// Does this handler handle a specific command?
    internal nonisolated func handles(_ command: any Command) -> Bool {
        if let _ = command as? CommandType {
            return true
        } else {
            return false
        }
    }

    public typealias Element = CommandType
   
    /// An iterable asynchronous sequence of the commands qeueued to this handler. Sink this!
    public func makeAsyncIterator() -> AsyncChannel<CommandType>.Iterator {
        channel.makeAsyncIterator()
    }
}
