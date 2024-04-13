
import AsyncAlgorithms
import Foundation

protocol EnqueuesCommands {
    func enqueue(_ item: CommandInQueue) async
}

/// Provides the actual *doing* for a ``Command``.
public final class CommandHandler<CommandType: Command>:
    Sendable,
    AsyncSequence,
    Identifiable,
    Hashable,
    EnqueuesCommands
{
    public static func == (lhs: CommandHandler<CommandType>, rhs: CommandHandler<CommandType>) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Each handler has individual identification.
    public let id = UUID()
    let from: SourceLocation

    private let channel: AsyncChannel<CommandType>

    internal init(_ from: SourceLocation) {
        self.from = from
        channel = AsyncChannel<CommandType>()
    }

    /// Queue up a command into this handler.
    func enqueue(_ item: CommandInQueue) async {
        switch item {
        case .finish:
            channel.finish()
        case let .process(command, _):
            if let handle = command as? CommandType {
                await channel.send(handle)
            }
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

    public typealias Element = CommandType

    /// An iterable asynchronous sequence of the commands qeueued to this handler. Sink this!
    public func makeAsyncIterator() -> AsyncChannel<CommandType>.Iterator {
        channel.makeAsyncIterator()
    }
}
