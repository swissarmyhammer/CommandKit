#if canImport(Network) && !os(watchOS)
    import Foundation
    import Network
    import os

    public extension CommandProcessor {
        /// Connect your command processor to devices nearby, over the local network and peer-to-peer Wi-Fi.
        ///
        /// One device hosts: it advertises a Bonjour service and takes in every device that joins. The others
        /// are participants: each finds a host, joins it, and finds it again by itself when the link drops.
        /// The host passes what each participant sends on to all the others, so every device at the table
        /// hears every other, and nothing comes back to the device that sent it. Commands the host passes on
        /// were already chosen by the ``Relay`` of the device that posted them.
        ///
        /// `onJoin` is called as each device joins, and `onLeave` as each one leaves, in that order.
        ///
        /// Apps list the service in Info.plist, see `Docs/nearby-devices.md`. The Apple Watch cannot join: watchOS
        /// keeps low-level networking for audio streaming apps.
        final class NearbyConnection: CommandProcessor.Connection {
            private let discovery: any NearbyDiscovery
            private let onJoin: Callback
            private let onLeave: Callback
            /// Where a host takes in participants.
            private var listener: NWListener?
            /// The participants at a host; a participant's one link to the host it joined, or is trying.
            private var links: [Link] = []
            /// A participant, looking for a host.
            private var browsing: Task<Void, Never>?
            /// The latest join or leave told to the app, so the next is told after it.
            private var announcing: Task<Void, Never>?

            /// - Parameters:
            ///   - commandProcessor: the processor whose commands go to the other devices, and that runs theirs.
            ///   - serviceType: the Bonjour service type, `dice` for the `_dice._tcp` service in Info.plist.
            ///   - mode: ``Connection/Mode/host`` advertises; ``Connection/Mode/participant`` finds a host and joins it.
            ///   - relay: which commands posted here go to the other devices.
            ///   - onJoin: called as each device joins: each participant at a host, the host at a participant.
            ///   - onLeave: called as each device that joined leaves.
            public convenience init(
                _ commandProcessor: CommandProcessor,
                serviceType: String,
                mode: Mode = .host,
                relay: Relay = .everything,
                onJoin: @escaping Callback,
                onLeave: @escaping Callback
            ) {
                self.init(commandProcessor, discovery: Bonjour(serviceType: serviceType), mode: mode, relay: relay, onJoin: onJoin, onLeave: onLeave)
            }

            init(
                _ commandProcessor: CommandProcessor,
                discovery: any NearbyDiscovery,
                mode: Mode,
                relay: Relay = .everything,
                onJoin: @escaping Callback,
                onLeave: @escaping Callback
            ) {
                self.discovery = discovery
                self.onJoin = onJoin
                self.onLeave = onLeave
                super.init(
                    mode: mode,
                    logger: Logger(subsystem: "CommandKit", category: "\(commandProcessor.id)/nearby"),
                    commandProcessor: commandProcessor
                )
                startRelaying(relay) { [weak self] message in
                    try self?.send(message.encoded())
                }
                switch mode {
                case .unknown:
                    break
                case .host:
                    listen()
                case .participant:
                    browse()
                }
            }

            isolated deinit {
                browsing?.cancel()
                stopListening()
                for link in links {
                    link.close()
                }
            }

            /// What every listener and connection runs: TCP, framed into messages, on the network discovery looks on.
            private var parameters: NWParameters {
                let tcp = NWProtocolTCP.Options()
                // commands are small, and a person is waiting on each one
                tcp.noDelay = true
                let parameters = NWParameters(tls: nil, tcp: tcp)
                parameters.defaultProtocolStack.applicationProtocols.insert(CommandFraming.options, at: 0)
                discovery.configure(parameters)
                return parameters
            }

            private func send(_ data: Data, except sender: Link? = nil) {
                for link in links where link.isReady && link !== sender {
                    link.send(data)
                }
            }

            private func handle(_ event: Link.Event, from link: Link) {
                switch event {
                case .ready:
                    // found and joined, so stop looking
                    browsing?.cancel()
                    browsing = nil
                    announce(onJoin)
                case let .message(data):
                    receive(data)
                    // participants hear one another through their host
                    if mode == .host {
                        send(data, except: link)
                    }
                case let .closed(wasReady):
                    links.removeAll { $0 === link }
                    if wasReady {
                        announce(onLeave)
                    }
                    if mode == .participant, browsing == nil {
                        browse()
                    }
                }
            }

            /// Tell the app a device came or went, after whatever it was told before.
            private func announce(_ callback: @escaping Callback) {
                announcing = Task { [weak self, previous = announcing] in
                    await previous?.value
                    guard let self else { return }
                    await callback(self)
                }
            }

            // MARK: host

            private func listen() {
                do {
                    let listener = try discovery.listener(using: parameters)
                    listener.newConnectionHandler = { [weak self] connection in
                        MainActor.assumeIsolated { self?.admit(connection) }
                    }
                    listener.stateUpdateHandler = { [weak self] state in
                        MainActor.assumeIsolated { self?.listenerChanged(state) }
                    }
                    listener.start(queue: .main)
                    self.listener = listener
                } catch {
                    logger.error("cannot listen: \(error)")
                }
            }

            private func listenerChanged(_ state: NWListener.State) {
                switch state {
                case .ready:
                    discovery.listening(on: listener?.port)
                case let .waiting(error):
                    // most often, the person has not allowed local network access yet
                    logger.info("listener waits: \(error)")
                case let .failed(error):
                    logger.error("listener failed: \(error)")
                    stopListening()
                    // the Bonjour daemon restarted, and takes a new registration
                    if error == .dns(DNSServiceErrorType(kDNSServiceErr_DefunctConnection)) {
                        listen()
                    }
                default:
                    break
                }
            }

            private func stopListening() {
                guard let listener else { return }
                listener.stateUpdateHandler = nil
                listener.newConnectionHandler = nil
                listener.cancel()
                self.listener = nil
                discovery.listening(on: nil)
            }

            private func admit(_ connection: NWConnection) {
                links.append(Link(connection, logger: logger) { [weak self] link, event in
                    self?.handle(event, from: link)
                })
            }

            // MARK: participant

            private func browse() {
                let hosts = discovery.hosts(using: parameters)
                browsing = Task { [weak self] in
                    for await found in hosts {
                        self?.found(found)
                    }
                }
            }

            private func found(_ hosts: [NWEndpoint]) {
                // still trying a host that is there to be found
                if let trying = links.first, hosts.contains(trying.endpoint) { return }
                for link in links {
                    link.close()
                }
                links = hosts.prefix(1).map { host in
                    Link(NWConnection(to: host, using: parameters), logger: logger) { [weak self] link, event in
                        self?.handle(event, from: link)
                    }
                }
            }
        }

        /// Nearby play used to run on MultipeerConnectivity, which Apple retired for the Network framework.
        @available(*, deprecated, renamed: "NearbyConnection")
        typealias MultipeerConnectivityConnection = NearbyConnection
    }

    /// One device at the other end of a ``CommandProcessor/NearbyConnection``, sending and receiving whole messages.
    @MainActor
    private final class Link {
        enum Event {
            case ready
            case message(Data)
            /// The link is gone, after it had been ready or before it ever was.
            case closed(wasReady: Bool)
        }

        let endpoint: NWEndpoint
        private(set) var isReady = false
        private var isClosed = false
        private let connection: NWConnection
        private let logger: Logger
        private let events: @MainActor (Link, Event) -> Void

        /// Start `connection`, telling `events` what happens on it until it closes.
        init(_ connection: NWConnection, logger: Logger, events: @escaping @MainActor (Link, Event) -> Void) {
            endpoint = connection.endpoint
            self.connection = connection
            self.logger = logger
            self.events = events
            connection.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.changed(state) }
            }
            connection.start(queue: .main)
            receive()
        }

        func send(_ data: Data) {
            connection.send(content: data, contentContext: CommandFraming.context, completion: .contentProcessed { [logger] error in
                if let error {
                    logger.error("send failed: \(error)")
                }
            })
        }

        /// Hang up, with nothing more said about it.
        func close() {
            isClosed = true
            connection.cancel()
        }

        private func changed(_ state: NWConnection.State) {
            switch state {
            case .ready:
                isReady = true
                events(self, .ready)
            case let .waiting(error):
                // no one answers yet; the connection tries again as the network changes
                logger.info("waiting for \(self.endpoint.debugDescription): \(error)")
            case let .failed(error):
                logger.info("\(self.endpoint.debugDescription) failed: \(error)")
                end()
            default:
                break
            }
        }

        private func receive() {
            connection.receiveMessage { [weak self] content, context, _, error in
                MainActor.assumeIsolated { self?.received(content, hungUp: error != nil || context?.isFinal == true) }
            }
        }

        private func received(_ content: Data?, hungUp: Bool) {
            guard !isClosed else { return }
            if let content {
                events(self, .message(content))
            }
            if hungUp {
                end()
            } else {
                receive()
            }
        }

        private func end() {
            guard !isClosed else { return }
            close()
            events(self, .closed(wasReady: isReady))
        }
    }
#endif
