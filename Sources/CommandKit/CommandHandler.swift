
import Foundation
import os
import Tagged

/// Allows generic dispatching from the CommandProcessor.
protocol HandlesCommands {
    func invoke(_ commandProcessor: CommandProcessor,
                _ header: CommandHeader,
                _ command: Command) async
}

/// Provides the actual *doing* for a ``Command``.
///
/// There is no need to create this class directly.
/// You add and remove handling closures with ``Command.on(file:line:_:_)`` and ``Command.off(_:_)``.
///
/// This is a multi-method, meaning for one invocation, many handlng blocks may be executed.
public final class CommandHandler<CommandType: Command>: HandlesCommands {
    /// Encapsulate command handling logic, the actual doing of your command, with this closure.
    public typealias HandlerClosure = (CommandInProcess<CommandType>) async throws -> Void

    /// A single handler installed for a ``Command``.
    public class SingleHandler {
        /// This handler was installed `on` this place in source. Handy for debugging and logging!
        public let handlerSource: SourceLocation

        /// Point up to the parent.
        private let parent: CommandHandler<CommandType>

        /// Closure provides the actual doing.
        private let handlerClosure: HandlerClosure

        init(parent: CommandHandler<CommandType>, handlerSource: SourceLocation, handlerClosure: @escaping HandlerClosure) {
            self.parent = parent
            self.handlerSource = handlerSource
            self.handlerClosure = handlerClosure
        }

        /// Invoke this one handler
        func invoke(_ commandProcessor: CommandProcessor,
                    _ header: CommandHeader,
                    _ command: Command) async
        {
            let logPrefix = "\(command.visualTag) \(command.typeName) at \(handlerSource)"
            
           
            // check those constraints
            switch invokeMode {
            case .always:
                // no op
                assert(true)
            case .origin:
                // posting and installation need to match
                guard commandProcessor.id == header.postedToCommandProcessorID else {
                    parent.logger.trace("\(logPrefix) skipping originOnly")
                    return 
                }
            case .remote:
                // posting and installation need to match
                guard commandProcessor.id != header.postedToCommandProcessorID else {
                    parent.logger.trace("\(logPrefix) skipping remoteOnly")
                    return
                }
            }
            
            do {
                // casting here specifies the generic going to the handler closure
                try await handlerClosure(CommandInProcess(commandProcessor: commandProcessor, header: header, command: command as! CommandType))
                parent.logger.trace("\(logPrefix) handled")
            } catch {
                parent.logger.error("\(logPrefix) \(error)")
            }
        }
        
        // MARK: invocation constraints
        // this is a fluent API to allow toggling
        
        private enum InvokeMode {
            case always
            case origin
            case remote
        }
        
        private var invokeMode = InvokeMode.always
       
        /// Switch to run only on the origin ``CommandProcessor`` where the command pas posted.
        ///
        /// This is useful to constrain a command in a multi device communication scenario.
        @discardableResult
        public func originOnly() -> Self {
            invokeMode = .origin
            return self
        }
        
        /// Switch to only run on a ``CommandProcessor`` other than the orinal posting location.
        @discardableResult
        public func remoteOnly() -> Self {
            invokeMode = .remote
            return self
        }
        
    }

    private var handlers: [SingleHandler] = []
    private let logger: Logger
    private let parent: CommandProcessor

    init(_ commandProcessor: CommandProcessor) {
        parent = commandProcessor
        logger = Logger(subsystem: "CommandKit", category: "\(CommandType.typeName)")
    }

    /// Turn on one new handler for a command.
    func on(
        handlerSource: SourceLocation,
        handlerClosure: @escaping HandlerClosure
    ) -> SingleHandler {
        let handler = SingleHandler(parent: self, handlerSource: handlerSource, handlerClosure: handlerClosure)
        handlers.append(handler)
        return handler
    }

    /// Turn off this handler -- all closures removed.
    func off() {
        handlers.removeAll()
    }

    /// Invoke all handlers.
    func invoke(_ commandProcessor: CommandProcessor,
                _ header: CommandHeader,
                _ command: Command) async
    {
        let commandSource = header.postedToCommandProcessorID == commandProcessor.id
            ? "at \(header.commandSource)"
            : "remote \(header.postedToCommandProcessorID)"
        let logPrefix = "\(command.visualTag) \(command.typeName) \(commandSource)"
        logger.trace("\(logPrefix) invoked")
        for handler in handlers {
            await handler.invoke(commandProcessor, header, command)
        }
    }
}
