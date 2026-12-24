import Foundation
import os
import Tagged

/// Allows generic dispatching from the ``CommandProcessor``.
@MainActor
protocol HandlesCommands: AnyObject {
    /// Runs every handler, and returns what went wrong in the ones that failed.
    func invoke(_ commandProcessor: CommandProcessor, _ header: CommandHeader, _ command: any Command) async -> [any Error]
}

/// A handler installed with ``Command/on(file:line:_:_:)``, of any command type: keep these to turn
/// a whole object's handlers off together when it goes away.
@MainActor
public protocol InstalledCommandHandler: AnyObject {
    /// Stop handling. Turning a handler off twice does nothing.
    func off()
}

/// Provides the actual *doing* for a ``Command``.
///
/// There is no need to create this class directly.
/// You add handling closures with ``Command/on(file:line:_:_:)``.
///
/// This is a multi-method, meaning for one invocation, many handling closures may be executed.
@MainActor
public final class CommandHandler<CommandType: Command>: HandlesCommands {
    /// Encapsulate command handling logic, the actual doing of your command, with this closure.
    public typealias HandlerClosure = @MainActor (CommandInProcess<CommandType>) async throws -> Void

    /// A single handler installed for a ``Command``.
    @MainActor
    public final class SingleHandler: InstalledCommandHandler {
        /// This handler was installed `on` this place in source. Handy for debugging and logging!
        public let handlerSource: SourceLocation
        /// The multi-method this handler belongs to, so it can remove itself.
        weak var owner: CommandHandler?

        private let handlerClosure: HandlerClosure
        private let logger: Logger

        /// Which command processors should run this handler.
        private enum InvokeMode {
            case always
            case origin
            case remote
        }

        private var invokeMode = InvokeMode.always

        init(handlerSource: SourceLocation, logger: Logger, handlerClosure: @escaping HandlerClosure) {
            self.handlerSource = handlerSource
            self.logger = logger
            self.handlerClosure = handlerClosure
        }

        /// Invoke this one handler, honoring ``originOnly()`` and ``remoteOnly()``. Returns its error if it fails.
        func invoke(_ commandProcessor: CommandProcessor, _ header: CommandHeader, _ command: CommandType) async -> (any Error)? {
            let onOrigin = commandProcessor.id == header.postedToCommandProcessorID
            let logPrefix = "\(command.visualTag) \(command.typeName) at \(handlerSource)"
            switch invokeMode {
            case .always:
                break
            case .origin where !onOrigin:
                logger.trace("\(logPrefix) skipping originOnly")
                return nil
            case .remote where onOrigin:
                logger.trace("\(logPrefix) skipping remoteOnly")
                return nil
            case .origin, .remote:
                break
            }
            do {
                try await handlerClosure(CommandInProcess(commandProcessor: commandProcessor, header: header, command: command))
                if !(command is UnloggedCommand) {
                    logger.trace("\(logPrefix) handled")
                }
                return nil
            } catch {
                logger.error("\(logPrefix) \(error)")
                return error
            }
        }

        public func off() {
            owner?.off(self)
        }

        // MARK: invocation constraints, a fluent API

        /// Run only on the origin ``CommandProcessor`` where the command was posted.
        ///
        /// This is useful to constrain a command in a multi device communication scenario.
        @discardableResult
        public func originOnly() -> Self {
            invokeMode = .origin
            return self
        }

        /// Run only on a ``CommandProcessor`` other than the original posting location.
        @discardableResult
        public func remoteOnly() -> Self {
            invokeMode = .remote
            return self
        }
    }

    private var handlers: [SingleHandler] = []
    private let logger = Logger(subsystem: "CommandKit", category: "\(CommandType.typeName)")

    init() {}

    /// Turn on one new handler for a command.
    func on(handlerSource: SourceLocation, handlerClosure: @escaping HandlerClosure) -> SingleHandler {
        let handler = SingleHandler(handlerSource: handlerSource, logger: logger, handlerClosure: handlerClosure)
        handler.owner = self
        handlers.append(handler)
        return handler
    }

    /// Turn off one handler.
    func off(_ handler: SingleHandler) {
        handlers.removeAll { $0 === handler }
    }

    /// Turn off every handler.
    func off() {
        handlers.removeAll()
    }

    /// Invoke all handlers, in the order they were installed. One failing does not stop the rest.
    func invoke(_ commandProcessor: CommandProcessor, _ header: CommandHeader, _ command: any Command) async -> [any Error] {
        guard let command = command as? CommandType else { return [] }
        if !(command is UnloggedCommand) {
            let source = header.postedToCommandProcessorID == commandProcessor.id
                ? "at \(header.commandSource)"
                : "remote \(header.postedToCommandProcessorID)"
            logger.trace("\(command.visualTag) \(command.typeName) \(source) invoked")
        }
        // snapshot, a handler may install more handlers while running
        var errors: [any Error] = []
        for handler in handlers {
            if let error = await handler.invoke(commandProcessor, header, command) {
                errors.append(error)
            }
        }
        return errors
    }
}
