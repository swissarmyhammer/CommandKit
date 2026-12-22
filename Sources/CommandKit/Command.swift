import Foundation
import Tagged

/// Adopt this protocol to define a new command.
///
/// A ``Command`` is plain data: `Codable` so it can travel between devices, and `Sendable`
/// so it can cross from the network into the ``CommandProcessor`` safely.
///
/// Learn more about <doc:CommandKit>.
public protocol Command: Codable, Sendable, TypeNamed {}

/// Place this marker protocol on a ``Command`` to keep it out of the trace log.
///
/// High frequency commands, like physics telemetry, would otherwise drown out everything else.
public protocol UnloggedCommand {}
