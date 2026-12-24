#if canImport(Network) && !os(watchOS)
    import Foundation
    import Network
    import os

    /// How a ``CommandProcessor/NearbyConnection`` host is found by the participants that join it.
    ///
    /// Devices find each other with ``Bonjour``; tests stand in a discovery of their own, so they can run
    /// two devices on one machine without depending on the local network.
    @MainActor
    protocol NearbyDiscovery {
        /// Narrow every listener and connection to the network where devices look for each other.
        func configure(_ parameters: NWParameters)

        /// The host's listener, made findable.
        func listener(using parameters: NWParameters) throws -> NWListener

        /// The host is listening on `port` or, given `nil`, has stopped.
        func listening(on port: NWEndpoint.Port?)

        /// Every host there is to join, now and again on each change, until the stream is cancelled.
        func hosts(using parameters: NWParameters) -> AsyncStream<[NWEndpoint]>
    }

    /// Hosts advertised over Bonjour, found on the local network and over peer-to-peer Wi-Fi.
    struct Bonjour: NearbyDiscovery {
        /// The service, as it is listed in `NSBonjourServices`: `_dice._tcp` for a service type of `dice`.
        let type: String

        nonisolated private static let logger = Logger(subsystem: "CommandKit", category: "bonjour")

        init(serviceType: String) {
            type = "_\(serviceType)._tcp"
        }

        func configure(_ parameters: NWParameters) {
            // Macs, iPhones and iPads play together without sharing a Wi-Fi network
            parameters.includePeerToPeer = true
        }

        func listener(using parameters: NWParameters) throws -> NWListener {
            let listener = try NWListener(using: parameters)
            // with no name, the service goes by this device's name
            listener.service = NWListener.Service(type: type)
            return listener
        }

        /// Bonjour advertises for as long as the listener runs; there is nothing more to say.
        func listening(on _: NWEndpoint.Port?) {}

        func hosts(using parameters: NWParameters) -> AsyncStream<[NWEndpoint]> {
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: parameters)
            let type = type
            return AsyncStream { found in
                browser.browseResultsChangedHandler = { results, _ in
                    found.yield(results.map(\.endpoint))
                }
                browser.stateUpdateHandler = { state in
                    switch state {
                    case let .waiting(error):
                        // most often, the person has not allowed local network access yet
                        Self.logger.info("browsing \(type) waits: \(error)")
                    case let .failed(error):
                        Self.logger.error("browsing \(type) failed: \(error)")
                        found.finish()
                    default:
                        break
                    }
                }
                found.onTermination = { _ in browser.cancel() }
                browser.start(queue: .main)
            }
        }
    }
#endif
