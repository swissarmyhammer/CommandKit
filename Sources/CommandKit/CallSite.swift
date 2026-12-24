

/// Where in source code a command was posted, or a handler installed.
///
/// Not `SourceLocation`, which Swift Testing defines too.
public struct CallSite:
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
