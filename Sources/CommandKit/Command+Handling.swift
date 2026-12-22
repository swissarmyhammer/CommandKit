import Foundation

/// Extending command to allow quick command handlers.
@MainActor
public extension Command {
    /// Install a new handler closure that will run when a command of this type is processed.
    ///
    /// This records the source location to aid in debugging. Keep the returned handler
    /// if you want to turn it ``off(_:_:)`` later.
    @discardableResult
    static func on(
        file: String = #fileID,
        line: UInt32 = #line,
        _ commandProcessor: CommandProcessor = .main,
        _ closure: @escaping CommandHandler<Self>.HandlerClosure
    ) -> CommandHandler<Self>.SingleHandler {
        commandProcessor[Self.self].on(handlerSource: .init(file: file, line: line), handlerClosure: closure)
    }

    /// Turn off one handler installed with ``on(file:line:_:_:)``.
    static func off(_ commandProcessor: CommandProcessor = .main, _ handler: CommandHandler<Self>.SingleHandler) {
        commandProcessor[Self.self].off(handler)
    }

    /// Turn off all handling for this command.
    static func offAll(_ commandProcessor: CommandProcessor = .main) {
        commandProcessor[Self.self].off()
    }
}
