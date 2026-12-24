#if canImport(Network) && !os(watchOS)
    @testable import CommandKit
    import Foundation
    import Network
    import Testing

    /// Discovery on this machine alone: a host listens on loopback, and participants find it here, not over Bonjour.
    @MainActor
    private final class Loopback: NearbyDiscovery {
        private var port: NWEndpoint.Port?
        private let changes = Broadcast<[NWEndpoint]>()
        /// What a host is told when it asks for a listener, if not one.
        var listenerFailure: NWError?

        private var hosts: [NWEndpoint] {
            port.map { [.hostPort(host: .ipv4(.loopback), port: $0)] } ?? []
        }

        func configure(_ parameters: NWParameters) {
            parameters.requiredInterfaceType = .loopback
        }

        func listener(using parameters: NWParameters) throws -> NWListener {
            if let listenerFailure { throw listenerFailure }
            return try NWListener(using: parameters)
        }

        func listening(on port: NWEndpoint.Port?) {
            self.port = port
            changes.yield(hosts)
        }

        func hosts(using _: NWParameters) -> AsyncStream<[NWEndpoint]> {
            let now = hosts, changes = changes.stream()
            return AsyncStream { found in
                found.yield(now)
                let forwarding = Task {
                    for await hosts in changes {
                        found.yield(hosts)
                    }
                }
                found.onTermination = { _ in forwarding.cancel() }
            }
        }
    }

    /// Devices playing together nearby, all on this machine, each with a processor of its own.
    @MainActor
    private final class Table {
        let heard = Recorder()
        let discovery = Loopback()
        /// `"host+"` when a device joins the host, `"host-"` when one leaves it, and so on for every device.
        private let news = Broadcast<String>()
        private var processors: [String: CommandProcessor] = [:]
        private var connections: [String: CommandProcessor.NearbyConnection] = [:]

        /// The device called `name` comes to the table, the same device as before if it was here already.
        @discardableResult
        func sit(_ name: String, as mode: CommandProcessor.Connection.Mode) -> CommandProcessor {
            let processor = processors[name] ?? device(name)
            connections[name] = CommandProcessor.NearbyConnection(
                processor, discovery: discovery, mode: mode,
                onJoin: { [news] _ in news.yield("\(name)+") },
                onLeave: { [news] _ in news.yield("\(name)-") }
            )
            return processor
        }

        /// The device called `name` leaves the table.
        func stand(_ name: String) {
            connections[name] = nil
        }

        /// Listen, from now on, for every piece of news in `expected`, in any order. Await the result to wait for it.
        func hearing(_ expected: String...) -> () async -> Void {
            let stream = news.stream()
            return {
                var waiting = expected
                for await item in stream where !waiting.isEmpty {
                    if let heard = waiting.firstIndex(of: item) { waiting.remove(at: heard) }
                    if waiting.isEmpty { return }
                }
            }
        }

        /// What the device called `name` heard, in order.
        func heard(by name: String) -> [String] {
            heard.messages.filter { $0.hasPrefix("\(name):") }
        }

        private func device(_ name: String) -> CommandProcessor {
            let processor = CommandProcessor()
            FunCommand.on(processor) { [heard] in heard.messages.append("\(name):\($0.command.message)") }
            processors[name] = processor
            return processor
        }
    }

    @MainActor
    @Suite("Nearby connection", .timeLimit(.minutes(1)))
    struct NearbyConnectionTests {
        /// A host and one participant, joined.
        private func hostAndAnn() async -> (Table, host: CommandProcessor, ann: CommandProcessor) {
            let table = Table()
            let joined = table.hearing("host+", "ann+")
            let host = table.sit("host", as: .host)
            let ann = table.sit("ann", as: .participant)
            await joined()
            return (table, host, ann)
        }

        @Test("a command crosses over the network, both ways, with no echo back")
        func crossing() async {
            let (table, host, ann) = await hostAndAnn()
            let atHost = host.arrival(of: FunCommand.self)
            FunCommand(message: "one").postTo(ann)
            #expect(await atHost()?.message == "one")

            // anything echoed back to ann would land ahead of this
            let atAnn = ann.arrival(of: FunCommand.self)
            FunCommand(message: "two").postTo(host)
            #expect(await atAnn()?.message == "two")
            #expect(table.heard.messages == ["ann:one", "host:one", "host:two", "ann:two"])
        }

        @Test("participants hear one another through the host, and never themselves")
        func throughTheHost() async {
            let table = Table()
            let joined = table.hearing("host+", "host+", "ann+", "bob+")
            let host = table.sit("host", as: .host)
            let ann = table.sit("ann", as: .participant)
            let bob = table.sit("bob", as: .participant)
            await joined()

            let atHost = host.arrival(of: FunCommand.self), atBob = bob.arrival(of: FunCommand.self)
            FunCommand(message: "from ann").postTo(ann)
            #expect(await atHost()?.message == "from ann")
            #expect(await atBob()?.message == "from ann")

            let backAtAnn = ann.arrival(of: FunCommand.self)
            FunCommand(message: "from bob").postTo(bob)
            #expect(await backAtAnn()?.message == "from bob")
            #expect(table.heard(by: "ann") == ["ann:from ann", "ann:from bob"])
            #expect(table.heard(by: "bob") == ["bob:from ann", "bob:from bob"])
        }

        @Test("a large message arrives whole, between the small ones around it")
        func framing() async {
            let (table, host, ann) = await hostAndAnn()
            // four bytes each: 4 MiB, far more than the network carries in one piece
            let large = String(repeating: "🎲", count: 1 << 20)
            let lastAtHost = host.arrival(of: FunCommand.self) { $0.message == "after" }
            for message in ["before", large, "after"] {
                FunCommand(message: message).postTo(ann)
            }
            _ = await lastAtHost()
            #expect(table.heard(by: "host") == ["host:before", "host:\(large)", "host:after"])
        }

        @Test("a participant that leaves is missed, and one that loses its host finds it again")
        func reconnect() async {
            let (table, host, ann) = await hostAndAnn()

            let annGone = table.hearing("host-")
            table.stand("ann")
            await annGone()
            let annBack = table.hearing("host+", "ann+")
            table.sit("ann", as: .participant)
            await annBack()

            let hostGone = table.hearing("ann-")
            table.stand("host")
            await hostGone()
            let hostBack = table.hearing("host+", "ann+")
            table.sit("host", as: .host)
            await hostBack()

            let atHost = host.arrival(of: FunCommand.self)
            FunCommand(message: "still here").postTo(ann)
            #expect(await atHost()?.message == "still here")
        }

        @Test("a participant gives up on a host that does not answer for one that does")
        func movesOn() async {
            let table = Table()
            // nothing listens on port 1
            table.discovery.listening(on: 1)
            let ann = table.sit("ann", as: .participant)
            let joined = table.hearing("host+", "ann+")
            let host = table.sit("host", as: .host)
            await joined()

            let atHost = host.arrival(of: FunCommand.self)
            FunCommand(message: "found you").postTo(ann)
            #expect(await atHost()?.message == "found you")
        }

        @Test("a host that cannot listen keeps playing alone, and lets go cleanly")
        func cannotListen() async {
            let table = Table()
            table.discovery.listenerFailure = .posix(.EADDRINUSE)
            let host = table.sit("host", as: .host)
            await FunCommand(message: "alone").invokeOn(host)
            table.stand("host")
            #expect(table.heard.messages == ["host:alone"])
        }

        @Test("a command that fails where it was posted is never sent")
        func failedStaysHome() async {
            let (table, host, ann) = await hostAndAnn()
            FunCommand.on(ann) { if $0.command.message == "refused" { throw Refused() } }
            let atHost = host.arrival(of: FunCommand.self)
            FunCommand(message: "refused").postTo(ann)
            FunCommand(message: "fine").postTo(ann)
            #expect(await atHost()?.message == "fine")
            #expect(table.heard.messages == ["ann:refused", "ann:fine", "host:fine"])
        }

        @Test("Bonjour advertises the app's service, over peer-to-peer Wi-Fi too")
        func bonjour() throws {
            let bonjour = Bonjour(serviceType: "dice")
            let parameters = NWParameters.tcp
            bonjour.configure(parameters)
            #expect(parameters.includePeerToPeer)
            let listener = try bonjour.listener(using: parameters)
            #expect(listener.service?.type == "_dice._tcp")
            listener.cancel()
        }

        @Test("a connection made for the app keeps its mode, and stays quiet until it has one")
        func appConnection() {
            let connection = CommandProcessor.NearbyConnection(
                CommandProcessor(), serviceType: "dice", mode: .unknown, onJoin: { _ in }, onLeave: { _ in }
            )
            #expect(connection.mode == .unknown)
        }
    }
#endif
