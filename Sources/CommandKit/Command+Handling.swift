
import Foundation

/// Extending command to allow quick command handlers.
public extension Command {
    /// Install a new handler closure that will run when a command of this type is posted.
    ///
    /// This records the source location to aid in debugging.
    @discardableResult
    static func on(
        file: String = #file,
        line: UInt32 = #line,
        _ commandProcessor: CommandProcessor = CommandProcessor.main,
        _ closure: @escaping CommandHandler<Self>.HandlerClosure
    ) -> CommandHandler<Self>.SingleHandler {
        let handler = commandProcessor[Self.self].on(
            handlerSource: .init(file: file, line: line),
            handlerClosure: closure
        )
        return handler
    }

    /// Turn off all handling for this command.
    ///
    /// Turn handling back ``on(file:line:_:_:)`` again by re-adding closures.
    static func off(
        _ commandProcessor: CommandProcessor = CommandProcessor.main,
        _ handler: @escaping CommandHandler<Self>.HandlerClosure
    ) {
        commandProcessor[Self.self].off()
    }
}
