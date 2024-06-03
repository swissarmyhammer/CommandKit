
import Foundation
import GroupActivities
import os

public extension CommandProcessor {
    /// Connect your command processor with a SharePlay group activity.
    class GroupSessionConnection<Activity: GroupActivity>:
        CommandProcessor.Connection
    {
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
                    onJoin: @escaping AsyncCallback,
                    onLeave: @escaping AsyncCallback)
        {
            self.session = session
            messenger = GroupSessionMessenger(session: session)
            let logger = Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/groupactivity")
            // pump messages from the command processor to the network -->
            let captureMessenger = messenger
            let captureLogger = logger
            outbound = Task {
                for await message in commandProcessor.subscribe() {
                    // only forward *our* posted commands -- we don't want to re-forward
                    guard message.commandHeader.postedToCommandProcessorID == commandProcessor.id else { continue }
                    do {
                        captureLogger.info("➡️ sending \(message.commandTypeName) from \(message.commandHeader.postedToCommandProcessorID)")
                        try await captureMessenger.send(message)
                    } catch {
                        captureLogger.error("Failed to send command \(message.commandTypeName) \(error)")
                    }
                }
            }
            inbound = Task {
                for await (message, _) in captureMessenger.messages(of: CommandMessage.self) {
                    do {
                        logger.info("⬅️ receiving \(message.commandTypeName) from \(message.commandHeader.postedToCommandProcessorID)")
                        try await commandProcessor.forward(command: message.asCommand(commandProcessor.codec), header: message.commandHeader)
                    } catch {
                        captureLogger.error("Failed to decode message \(error)")
                    }
                }
            }
            super.init(mode: mode, logger: logger, commandProcessor: commandProcessor)
            // monitoring state changes
            Task {
                for try await sessionState in session.$state.values {
                    switch sessionState {
                    case let .invalidated(reason):
                        captureLogger.info("invalidated \(reason)")
                        do {
                            try await onLeave(self)
                        } catch {
                            captureLogger.error("\(error)")
                        }
                    case .waiting:
                        captureLogger.info("waiting \(session)")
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
            // the all powerful join
            session.join()
        }
    }
}
