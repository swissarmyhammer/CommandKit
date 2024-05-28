
import Foundation
import GroupActivities
import Tagged

/// Adopt this protocol to define a new command.
///
/// A ``Command`` is `Codable` and `Sendable` -- commands are inteded to be sent
/// between different machines and devices to allow remote invocation and synchronization of state.
///
/// Learn more about <doc:CommandKit>.
public protocol Command: Codable, TypeNamed {}

extension Command {
    /// A dictionary key for each unique command type.
    static var typeId: ObjectIdentifier { return ObjectIdentifier(Self.self) }

    /// A dictionary key for each command's type.
    var typeId: ObjectIdentifier {
        return ObjectIdentifier(Self.self)
    }
}

/// Place this marker protocol on a ``Command`` to prevent os logging inside the ``CommandProcessor``.
public protocol UnloggedCommand {}
