#if canImport(WatchConnectivity) && (os(iOS) || os(watchOS))
    import Foundation
    import os
    import WatchConnectivity

    public extension CommandProcessor {
        /// Connect the command processors on an iPhone and its paired Apple Watch.
        ///
        /// The watch link is a skinny pipe, so give it a narrow ``Relay``, say just the commands that
        /// report a finished roll. Messages go live when the counterpart is reachable, and otherwise
        /// queue as user info transfers that arrive the next time the other app runs.
        final class WatchConnection: CommandProcessor.Connection {
            private let delegate: WatchDelegate

            public init(_ commandProcessor: CommandProcessor, relay: Relay, onJoin: @escaping Callback = { _ in }) {
                delegate = WatchDelegate()
                super.init(
                    mode: .participant,
                    logger: Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/watch"),
                    commandProcessor: commandProcessor
                )
                delegate.connection = self
                delegate.onJoin = onJoin
                guard WCSession.isSupported() else {
                    logger.info("watch connectivity unsupported")
                    return
                }
                let session = WCSession.default
                session.delegate = delegate
                session.activate()
                startRelaying(relay) { message in
                    let payload: [String: Any] = try [WatchDelegate.key: JSONEncoder().encode(message)]
                    guard session.activationState == .activated else { return }
                    if session.isReachable {
                        session.sendMessage(payload, replyHandler: nil) { _ in
                            // live delivery failed, fall back to queued delivery
                            session.transferUserInfo(payload)
                        }
                    } else {
                        session.transferUserInfo(payload)
                    }
                }
            }
        }
    }

    /// WatchConnectivity calls back on its own queue; this hops everything onto the main actor.
    private final class WatchDelegate: NSObject, WCSessionDelegate, @unchecked Sendable {
        static let key = "commandMessage"
        @MainActor weak var connection: CommandProcessor.WatchConnection?
        @MainActor var onJoin: CommandProcessor.Connection.Callback?
        private let logger = Logger(subsystem: "CommandKit", category: "watch")

        func session(_: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
            if let error {
                logger.error("activation \(error)")
            }
            guard state == .activated else { return }
            Task { @MainActor in
                guard let connection else { return }
                await onJoin?(connection)
            }
        }

        #if os(iOS)
            func sessionDidBecomeInactive(_: WCSession) {}

            func sessionDidDeactivate(_ session: WCSession) {
                // switching between watches, reactivate for the new one
                session.activate()
            }
        #endif

        func session(_: WCSession, didReceiveMessage message: [String: Any]) {
            deliver(message)
        }

        func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
            deliver(userInfo)
        }

        private func deliver(_ payload: [String: Any]) {
            guard let data = payload[Self.key] as? Data,
                  let message = try? JSONDecoder().decode(CommandMessage.self, from: data)
            else {
                logger.error("undecodable watch payload")
                return
            }
            Task { @MainActor in connection?.receive(message) }
        }
    }
#endif
