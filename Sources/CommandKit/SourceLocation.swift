

/// Track down where it came from in source code.
public struct SourceLocation:
    Codable,
    CustomDebugStringConvertible,
    CustomStringConvertible,
    Sendable
{
    /// Source file that generated the command.
    public let file: String
    /// Source line that generated the command.
    public let line: UInt32
    public var debugDescription: String {
        return "\(file):\(line)"
    }

    public var description: String {
        return "\(file):\(line)"
    }
}
