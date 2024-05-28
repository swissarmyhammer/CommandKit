
import AsyncAlgorithms
import Foundation
import Tagged

/// A sequence of ``CommandMessage``.
public final class CommandMessageChannel: AsyncSequence {
    public typealias Element = CommandMessage

    private let channel: AsyncChannel<Element>
    private let codec: TypeNamedCodec

    internal init(_ codec: TypeNamedCodec) {
        self.channel = .init()
        self.codec = codec
    }

    /// Queue up a command into this handler.
    internal func enqueue(_ commandMessage: CommandMessage) async {
        await channel.send(commandMessage)
    }

    /// An iterable asynchronous sequence of the commands qeueued to this handler. Sink this!
    public func makeAsyncIterator() -> AsyncChannel<Element>.Iterator {
        channel.makeAsyncIterator()
    }

    /// Post the finish message and end the channel.
    internal func finish() async {
        channel.finish()
    }
}
