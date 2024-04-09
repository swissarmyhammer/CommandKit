import Foundation
import Observation

/// Submit individual``Command`` instances here for processing.
///
/// ``Command`` provides the data -- arguments -- needed to act.
/// ``CommandHandler`` provides the code -- closure -- to do the acting.
/// ``CommandProcessor`` provides the coordination between ``Command`` and ``CommandHandler``
///
/// Individual ``Command`` instances are submitted, and then dispatched to zero or more ``CommandHandler``
/// asynchronously, allowing highly parallel processing. This means that the order you call ``handle``  does
/// not matter.
///
@Observable
public class CommandProcessor {
  
    /// The main command processor, a singleton for convenient use in SwiftUI and RealityKit.
    public static let main = CommandProcessor()
    
    private let keepAliveLock = NSLock()
    /// Keep track of all handlers in case a caller discards a result from ``handle``.
    private var keepAlive: [any CommandHandler] = []

    /// Install a new ``CommandHandler`` for a specific ``Command``.
    ///
    /// This returns immediately. Hang on to the return value if you with to cancel
    /// this command in the future.
    @discardableResult
    public func handle<CommandType: Command>(_ forType: CommandType.Type, _ closure: @escaping (_: CommandType) async -> Void) -> any CommandHandler {
        let handler: ActiveCommandHandler<CommandType> = .init(closure, cancel)
        keepAliveLock.withLock {
            keepAlive.append(handler)
        }
        return handler
    }

    /// Post up a new ``Command`` to process, allowing all ``CommandHandler`` instances a
    /// chance to act.
    ///
    /// Posting a command is one way from the caller and returns immediately. The actual command
    /// handling execution is asynchonously handled by each ``CommandHandler`` that has been installled
    /// via `handle`.
    public func post<CommandType: Command>(_ command: CommandType) {
        Task {
            await self.enqueue(command)
        }
    }

    /// Await all pending commands to finish processing, remove all handlers, and stop.
    ///
    /// Once called, this ``CommandProcessor`` is in a completely reset state and will not process commands
    /// again unless you make subsequent calls to ``handle``
    public func drainStop() async {
        // snapshot, we'll be mutating
        for handler in keepAlive.map({ $0 }) {
            await handler.drainStop()
        }
    }

    /// Enqueue a single ``Command``, handing it off to each installed ``CommandHandler`` asyncronously.
    ///
    /// This does not return until the ``Command`` is submitted to
    /// each potential ``CommandHandler``.
    ///
    /// Remember that the handling itself is asynchonrous, and the ``CommandHandler`` closures will execute later.
    @discardableResult
    public func enqueue<CommandType: Command>(_ command: CommandType) async -> [any CommandHandler] {
        // no sense forwarding commands where they are not needed
        let justForCommand = keepAliveLock.withLock {
            self.keepAlive.filter { $0.handles(command) }
        }
        // queue up commands in each handler channel
        for handler in justForCommand {
            await handler.process(command)
        }
        // at this point all commands are been enqueued
        return justForCommand
    }

    /// Cancel a handler, called back from ``CommandHandler.cancel``.
    private func cancel(_ handler: any CommandHandler) {
        keepAliveLock.withLock {
            keepAlive.removeAll { $0.id == handler.id }
        }
    }
}
