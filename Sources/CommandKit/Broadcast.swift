import Foundation

/// Hands out buffered streams and yields each element to all of them, so a slow listener never blocks the sender.
///
/// A stream leaves when its listener stops iterating; every stream ends when the broadcast goes away.
@MainActor
final class Broadcast<Element: Sendable> {
    private var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]

    /// No one is listening, so there is no need to build an element.
    var isEmpty: Bool { continuations.isEmpty }

    /// A new stream of every element yielded from now on.
    func stream() -> AsyncStream<Element> {
        let key = UUID()
        let (stream, continuation) = AsyncStream<Element>.makeStream()
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.continuations[key] = nil }
        }
        continuations[key] = continuation
        return stream
    }

    func yield(_ element: Element) {
        for continuation in continuations.values {
            continuation.yield(element)
        }
    }

    isolated deinit {
        for continuation in continuations.values {
            continuation.finish()
        }
    }
}
