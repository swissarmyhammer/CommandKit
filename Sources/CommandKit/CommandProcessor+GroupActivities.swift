#if canImport(GroupActivities) && !os(watchOS)
    import Foundation
    import GroupActivities
    import os

    public extension CommandProcessor {
        /// Connect your command processor with a SharePlay group activity.
        final class GroupSessionConnection<Activity: GroupActivity>: CommandProcessor.Connection {
            private let session: GroupSession<Activity>
            private let messenger: GroupSessionMessenger
            private var inbound: Task<Void, Never>?
            private var stateWatch: Task<Void, Never>?

            public init(
                _ commandProcessor: CommandProcessor,
                _ session: GroupSession<Activity>,
                mode: Mode = .host,
                relay: Relay = .everything,
                onJoin: @escaping Callback,
                onLeave: @escaping Callback
            ) {
                self.session = session
                // telemetry heavy, so unreliable delivery keeps latency low; state commands are idempotent
                messenger = GroupSessionMessenger(session: session, deliveryMode: .unreliable)
                super.init(
                    mode: mode,
                    logger: Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/groupactivity"),
                    commandProcessor: commandProcessor
                )
                let messenger = messenger
                startRelaying(relay) { message in
                    try await messenger.send(message)
                }
                inbound = Task { [weak self] in
                    for await (message, _) in messenger.messages(of: CommandMessage.self) {
                        self?.receive(message)
                    }
                }
                stateWatch = Task { [weak self] in
                    for await state in session.$state.values {
                        guard let self else { return }
                        switch state {
                        case let .invalidated(reason):
                            logger.info("invalidated \(reason)")
                            await onLeave(self)
                        case .waiting:
                            logger.info("waiting")
                        case .joined:
                            logger.info("joined")
                            await onJoin(self)
                        @unknown default:
                            logger.info("unknown state")
                        }
                    }
                }
                // the all powerful join
                session.join()
            }

            isolated deinit {
                inbound?.cancel()
                stateWatch?.cancel()
            }
        }
    }
#endif
