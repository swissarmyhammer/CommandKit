
import Foundation
import MultipeerConnectivity
import os

extension CommandProcessor {
    /// Connect your command processor to other processes with MultipeerConnectivity
    public class MultipeerConnectivityConnection:
        CommandProcessor.Connection,
        MCNearbyServiceAdvertiserDelegate,
        MCNearbyServiceBrowserDelegate,
        MCSessionDelegate {


        let peerID: MCPeerID
        private let serviceAdvertiser: MCNearbyServiceAdvertiser
        private let serviceBrowser: MCNearbyServiceBrowser
        private let session: MCSession


        typealias MessagePumpTask = Task<Void, Never>
        let outbound: MessagePumpTask
        public typealias AsyncCallback = (MultipeerConnectivityConnection) async throws -> Void
        private let onJoin: AsyncCallback
        private let onLeave: AsyncCallback

        /// Connect a command processor to multipeer networking.
        ///
        /// Service names will need to be listed as Bonjour services in Info.plist with format:
        /// _ServiceType._TransportProtocolName.
        public init(
            _ commandProcessor: CommandProcessor,
            serviceType: String,
            mode: Mode = Mode.host,
            onJoin: @escaping AsyncCallback,
            onLeave: @escaping AsyncCallback
        ) {
            self.onJoin = onJoin
            self.onLeave = onLeave
            let logger = Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/multipeer")
            peerID = .init(displayName: "\(commandProcessor.id)")
            session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .none)
            serviceAdvertiser = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: serviceType)
            serviceBrowser = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)

            // pump messages from the command processor to the network -->
            let captureSession = session
            let captureLogger = logger
            let capturePeerID = peerID
            outbound = Task {
                for await message in commandProcessor.subscribe() {
                    // need peers otherwise there is nothing to do
                    guard captureSession.connectedPeers.count > 0 else { continue }
                    // only forward *our* posted commands -- we don't want to re-forward
                    guard message.commandHeader.postedToCommandProcessorID == commandProcessor.id else { continue }
                    // forwarding to all connected peers
                    do {
                        captureLogger.info("➡️ sending \(message.commandTypeName) from \(capturePeerID) to \(captureSession.connectedPeers)")
                        let data = try JSONEncoder().encode(message)
                        try captureSession.send(data, toPeers: captureSession.connectedPeers, with: .unreliable)
                    } catch {
                        captureLogger.error("Failed to send command \(message.commandTypeName) \(error)")
                    }
                }
            }
            // inbound messages are handled via the session delegate

            super.init(mode: mode, logger: logger, commandProcessor: commandProcessor)
            session.delegate = self
            serviceAdvertiser.delegate = self
            serviceBrowser.delegate = self

            // client server like semantics
            switch mode {
            case .unknown:
                // no op
                assert(true)
            case .host:
                serviceAdvertiser.startAdvertisingPeer()
            case .participant:
                serviceBrowser.startBrowsingForPeers()
            }
        }

        deinit {
            serviceAdvertiser.stopAdvertisingPeer()
            serviceBrowser.stopBrowsingForPeers()
        }

        // MARK: MCNearbyServiceAdvertiserDelegate

        public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
            logger.error("advertiser \(error)")
        }

        public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
            // auto accept
            invitationHandler(true, session)
            logger.error("accepting from \(self.peerID) to \(peerID)")
        }

        // MARK: MCNearbyServiceBrowserDelegate

        public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
            logger.error("browser error \(error)")
        }

        public func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
            browser.invitePeer(peerID, to: session, withContext: nil, timeout: 30)
            logger.info("\(self.peerID) connected to \(peerID)")
        }

        public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
            logger.info("\(self.peerID) disconnected from \(peerID)")
        }

        // MARK: MCSessionDelegate

        public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
            // self connected, run the local join event
            switch state {
            case .connected:
                logger.info("connected from \(self.peerID) to \(peerID)")
                // need to stop browsing now, we are connected!
                serviceBrowser.stopBrowsingForPeers()
                // join callback
                Task {
                    do {
                        try await self.onJoin(self)
                    } catch {
                        logger.error("\(error)")
                    }
                }
            case .connecting:
                logger.info("connecting from \(self.peerID) to \(peerID)")
            case .notConnected:
                logger.info("disconnected from \(self.peerID) to \(peerID)")
                if mode == .participant {
                    // look for new peers again
                    serviceBrowser.startBrowsingForPeers()
                }
                // leave callback
                Task {
                    do {
                        try await self.onLeave(self)
                    } catch {
                        logger.error("\(error)")
                    }
                }

            @unknown default:
                logger.info("unknown case from \(self.peerID) to \(peerID)")
            }
        }

        public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
            do {
                let message = try JSONDecoder().decode(CommandMessage.self, from: data)
                logger.info("⬅️ receiving \(message.commandTypeName) from \(peerID) to \(self.peerID)")
                Task {
                    try await commandProcessor.forward(command: message.asCommand(commandProcessor.codec), header: message.commandHeader)
                }
            } catch {
                logger.error("Failed to decode message \(error)")
            }
        }

        public func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {
        }

        public func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
        }

        public func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        }
    }
}
