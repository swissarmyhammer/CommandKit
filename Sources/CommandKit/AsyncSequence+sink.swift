import AsyncAlgorithms
import os

fileprivate struct Sink<Element>: Cancellable {
    fileprivate let pump: Task<Void, Never>
    fileprivate let runLoop: Task<Void, Never>
    fileprivate let channel: AsyncChannel<Element>

    func cancel() {
        channel.finish()
        pump.cancel()
    }

    func drainStop() async {
        channel.finish()
        let _ = await runLoop.result
    }
}

extension AsyncSequence {
    /// Consume every element in the sequence with a closure.
    ///
    /// `sink` is an endcap that comsumes every element in the sequence.
    ///
    /// - Parameters
    ///     - closure: executed for every item in the sequence
    ///
    /// - Returns: A ``Cancellable`` that lets you end processing and finish the sequence.
    @discardableResult
    public func sink(_ closure: @escaping (Element) async -> Void) -> Cancellable {
        let channel = AsyncChannel<Element>()
        // pump elements along, this creates a place to cancel and consume errors
        let pump = Task {
            do {
                for try await element in self {
                    if Task.isCancelled {
                        return
                    }
                    await channel.send(element)
                }
            } catch {
                // this is a non-throwing sink, errors are simply consumed
                Logger().error("`sink` ends in error: \(error).")
            }
        }
        // run loop for the closure
        let runLoop = Task {
            for await element in channel {
                await closure(element)
            }
        }
        return Sink<Element>(pump: pump, runLoop: runLoop, channel: channel)
    }
}
