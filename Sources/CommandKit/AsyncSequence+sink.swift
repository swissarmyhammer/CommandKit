import AsyncAlgorithms
import Foundation
import os

/// Provides the ability to be cancelled.
public protocol Cancellable {
    /// Ask for cancellation at the next available opportunity.
    func cancel()

    /// Await all pending work completion, and then become inactive.
    func drainStop() async
}

private struct Sink<Element>: Cancellable {
    fileprivate let pump: Task<Void, Never>
    fileprivate let runLoop: Task<Void, Never>
    fileprivate let channel: AsyncChannel<Element>

    func cancel() {
        pump.cancel()
    }

    func drainStop() async {
        let _ = await runLoop.result
    }
}

public extension AsyncSequence {
    /// Consume every element in the sequence with a closure.
    ///
    /// `sink` is an endcap that comsumes every element in the sequence.
    ///
    /// - Parameters
    ///     - closure: executed for every item in the sequence
    ///
    /// - Returns: A ``Cancellable`` that lets you end processing and finish the sequence.
    @discardableResult
    func sink(_ closure: @escaping (Element) async -> Void, file: String = #file, line: UInt32 = #line) -> Cancellable {
        let location = SourceLocation(file: file, line: line)
        let tag = String.randomEmoji()
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "sink \(Element.self)")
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
                channel.finish()
            } catch {
                // this is a non-throwing sink, errors are simply consumed
                Logger().error("`\(tag) sink` ends in error: \(error).")
            }
        }
        // run loop for the closure
        let runLoop = Task {
            logger.info("\(tag) runLoop starting \(Element.self) from \(location)")
            for await element in channel {
                if element is UnloggedCommand {
                    await closure(element)
                } else {
                    logger.trace("\(tag) handling \(Element.self) from \(location)")
                    await closure(element)
                    logger.trace("\(tag) handled \(Element.self)")
                }
            }
            logger.info("\(tag) runLoop complete \(Element.self)")
        }
        return Sink<Element>(pump: pump, runLoop: runLoop, channel: channel)
    }
}
