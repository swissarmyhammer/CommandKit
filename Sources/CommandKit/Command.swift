
import Foundation

/// Adopt this protocol to define a single unit of work, described a message.
///
/// A ``Command`` is not required to have logic to 'handle itself' as in the classic command pattern.
///
/// Use ``CommandProcessor.handle`` to install  zero or more``CommandHandler`` closures
/// to provide command specific logic for a type adopting ``Command``.
///
/// A ``Command`` is `Codable` and `Sendable` -- commands are inteded to be sent
/// between different machines and devices to allow remote invocation and synchronization of state.
public protocol Command: Codable, Sendable, Identifiable {
}
