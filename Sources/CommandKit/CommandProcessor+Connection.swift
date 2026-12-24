import Foundation
import Observation
import os
import Tagged

public extension CommandProcessor {
    /// Decides which commands a ``Connection`` sends to its peers.
    struct Relay: Sendable {
        let shouldRelay: @Sendable (TypeNamed.TypeName) -> Bool

        /// Send every command posted on this device.
        public static let everything = Relay { _ in true }

        /// Send only these command types; handy for skinny pipes like the Watch link.
        public static func only(_ types: [any Command.Type]) -> Relay {
            let names = Set(types.map { $0.typeName })
            return Relay { names.contains($0) }
        }
    }

    /// Network command processors on different user's devices.
    ///
    /// A connection sends peers the commands that were *posted on this device* and succeeded here, from
    /// ``CommandProcessor/outgoing()``, and feeds commands from peers into the local ``CommandProcessor``.
    /// It never re-forwards, so there are no echo storms.
    @MainActor
    @Observable
    class Connection {
        public enum Mode: Codable, Sendable {
            case unknown
            case host
            case participant
        }

        public typealias Callback = @MainActor (Connection) async -> Void

        public let mode: Mode
        @ObservationIgnored let logger: Logger
        @ObservationIgnored let commandProcessor: CommandProcessor
        @ObservationIgnored private var outbound: Task<Void, Never>?

        init(mode: Mode, logger: Logger, commandProcessor: CommandProcessor) {
            self.mode = mode
            self.logger = logger
            self.commandProcessor = commandProcessor
        }

        isolated deinit {
            outbound?.cancel()
        }

        /// Pump local commands that pass the relay out through `send`.
        func startRelaying(_ relay: Relay, send: @escaping @MainActor (CommandMessage) async throws -> Void) {
            let processor = commandProcessor
            let logger = logger
            // subscribe now, not when the task first runs, or what is processed in between is never sent
            let messages = processor.outgoing()
            outbound = Task {
                for await message in messages {
                    guard relay.shouldRelay(message.commandTypeName) else { continue }
                    do {
                        try await send(message)
                    } catch {
                        logger.error("Failed to send command \(message.commandTypeName) \(error)")
                    }
                }
            }
        }

        /// Feed a message from a peer into the local command processor.
        func receive(_ message: CommandMessage) {
            do {
                try commandProcessor.forward(command: message.asCommand(commandProcessor.codec), header: message.commandHeader)
            } catch {
                logger.error("Failed to decode \(message.commandTypeName) \(error)")
            }
        }

        /// Feed a message from a peer, as the bytes ``CommandMessage/encoded()`` made, into the local command processor.
        func receive(_ data: Data) {
            do {
                try receive(CommandMessage(encoded: data))
            } catch {
                logger.error("Undecodable message \(error)")
            }
        }
    }
}
