/// A ``Command`` that one of its handlers could not carry out.
///
/// Get these from ``CommandProcessor/failures()``.
public struct CommandFailure: Sendable {
    /// What was asked for.
    public let command: any Command
    /// Where and when it was asked for.
    public let header: CommandHeader
    /// What the handler threw.
    public let error: any Error
}
