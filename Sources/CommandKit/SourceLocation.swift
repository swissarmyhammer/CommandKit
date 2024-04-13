

/// Track down where it came from...
struct SourceLocation: Codable, CustomDebugStringConvertible, CustomStringConvertible {
    /// Source file that generated the command.
    let file: String
    /// Source line that generated the command.
    let line: UInt32
    var debugDescription: String {
        return "\(file):\(line)"
    }
    var description: String {
        return "\(file):\(line)"
    }
}
