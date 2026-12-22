#if canImport(MultipeerConnectivity) && !os(watchOS)
    import Foundation
    import MultipeerConnectivity
    import os

    public extension CommandProcessor {
        /// Connect your command processor to nearby devices with MultipeerConnectivity.
        ///
        /// Service names will need to be listed as Bonjour services in Info.plist with format:
        /// `_ServiceType._tcp` and `_ServiceType._udp`.
        final class MultipeerConnectivityConnection: CommandProcessor.Connection {
            private let peerID: MCPeerID
            private let session: MCSession
            private let advertiser: MCNearbyServiceAdvertiser
            private let browser: MCNearbyServiceBrowser
            private let delegate: Delegate

            public init(
                _ commandProcessor: CommandProcessor,
                serviceType: String,
                mode: Mode = .host,
                relay: Relay = .everything,
                onJoin: @escaping Callback,
                onLeave: @escaping Callback
            ) {
                peerID = MCPeerID(displayName: "\(commandProcessor.id)")
                session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .none)
                advertiser = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: serviceType)
                browser = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
                delegate = Delegate(session: session)
                super.init(
                    mode: mode,
                    logger: Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/multipeer"),
                    commandProcessor: commandProcessor
                )
                let session = session
                startRelaying(relay) { message in
                    guard !session.connectedPeers.isEmpty else { return }
                    try session.send(JSONEncoder().encode(message), toPeers: session.connectedPeers, with: .unreliable)
                }
                delegate.connection = self
                delegate.onJoin = onJoin
                delegate.onLeave = onLeave
                session.delegate = delegate
                advertiser.delegate = delegate
                browser.delegate = delegate

                // client server like semantics
                switch mode {
                case .unknown:
                    break
                case .host:
                    advertiser.startAdvertisingPeer()
                case .participant:
                    browser.startBrowsingForPeers()
                }
            }

            isolated deinit {
                advertiser.stopAdvertisingPeer()
                browser.stopBrowsingForPeers()
                session.disconnect()
            }

            fileprivate func peerChanged(_ state: MCSessionState) {
                switch state {
                case .connected:
                    // connected, so stop looking
                    browser.stopBrowsingForPeers()
                case .notConnected where mode == .participant:
                    // look for new peers again
                    browser.startBrowsingForPeers()
                default:
                    break
                }
            }
        }
    }

    /// MultipeerConnectivity calls back on its own queues; this hops everything onto the main actor.
    private final class Delegate: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate, @unchecked Sendable {
        let session: MCSession
        @MainActor weak var connection: CommandProcessor.MultipeerConnectivityConnection?
        @MainActor var onJoin: CommandProcessor.Connection.Callback?
        @MainActor var onLeave: CommandProcessor.Connection.Callback?
        private let logger = Logger(subsystem: "CommandKit", category: "multipeer")

        init(session: MCSession) {
            self.session = session
        }

        func advertiser(_: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
            logger.error("advertiser \(error)")
        }

        func advertiser(_: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer _: MCPeerID, withContext _: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
            // auto accept, this is a friendly game of dice
            invitationHandler(true, session)
        }

        func browser(_: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
            logger.error("browser \(error)")
        }

        func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo _: [String: String]?) {
            browser.invitePeer(peerID, to: session, withContext: nil, timeout: 30)
        }

        func browser(_: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
            logger.info("lost \(peerID)")
        }

        func session(_: MCSession, peer _: MCPeerID, didChange state: MCSessionState) {
            Task { @MainActor in
                guard let connection else { return }
                connection.peerChanged(state)
                switch state {
                case .connected:
                    await onJoin?(connection)
                case .notConnected:
                    await onLeave?(connection)
                default:
                    break
                }
            }
        }

        func session(_: MCSession, didReceive data: Data, fromPeer _: MCPeerID) {
            guard let message = try? JSONDecoder().decode(CommandMessage.self, from: data) else {
                logger.error("undecodable message")
                return
            }
            Task { @MainActor in connection?.receive(message) }
        }

        func session(_: MCSession, didReceive _: InputStream, withName _: String, fromPeer _: MCPeerID) {}
        func session(_: MCSession, didStartReceivingResourceWithName _: String, fromPeer _: MCPeerID, with _: Progress) {}
        func session(_: MCSession, didFinishReceivingResourceWithName _: String, fromPeer _: MCPeerID, at _: URL?, withError _: Error?) {}
    }
#endif
