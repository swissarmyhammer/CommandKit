
import Foundation
import GroupActivities
import os

extension CommandProcessor {
    /// Connect your command processor with a SharePlay group activity.
    public class GroupSessionConnection<Activity: GroupActivity>:
        CommandProcessor.Connection {
        public enum Mode {
            case host
            case participant
        }

        public let mode: Mode
        private let logger: Logger

        let commandProcessor: CommandProcessor
        private let session: GroupSession<Activity>
        private let messenger: GroupSessionMessenger

        typealias MessagePumpTask = Task<Void, Never>
        let outbound: MessagePumpTask
        let inbound: MessagePumpTask
        public typealias AsyncCallback = (GroupSessionConnection<Activity>) async throws -> Void

        public init(_ commandProcessor: CommandProcessor,
                    _ session: GroupSession<Activity>,
                    serviceType: String,
                    mode: Mode = Mode.host,
                    onJoin: @escaping AsyncCallback) {
            self.commandProcessor = commandProcessor
            self.session = session
            messenger = GroupSessionMessenger(session: session)
            self.mode = mode
            logger = Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/groupactivity")
            // pump messages from the command processor to the network -->
            let captureMessenger = messenger
            let captureLogger = logger
            outbound = Task {
                for await message in commandProcessor.subscribe() {
                    // only forward *our* posted commands -- we don't want to re-forward
                    if message.commandHeader.postedToCommandProcessorID == commandProcessor.id {
                        do {
                            try await captureMessenger.send(message)
                        } catch {
                            captureLogger.error("Failed to send command \(message.commandTypeName) \(error)")
                        }
                    }
                }
            }
            inbound = Task {
                for await (message, _) in captureMessenger.messages(of: CommandMessage.self) {
                    do {
                        try await commandProcessor.forward(command: message.asCommand(commandProcessor.codec), header: message.commandHeader)
                    } catch {
                        captureLogger.error("Failed to decode message \(error)")
                    }
                }
            }
            super.init()
            // monitoring state changes
            Task {
                for try await sessionState in session.$state.values {
                    switch sessionState {
                    case let .invalidated(reason):
                        captureLogger.error("\(reason)")
                    case .waiting:
                        captureLogger.info("waiting for \(session)")
                    case .joined:
                        captureLogger.info("joined \(session)")
                        do {
                            try await onJoin(self)
                        } catch {
                            captureLogger.error("\(error)")
                        }

                    @unknown default:
                        captureLogger.info("unknown state")
                    }
                }
            }
        }
    }
}
