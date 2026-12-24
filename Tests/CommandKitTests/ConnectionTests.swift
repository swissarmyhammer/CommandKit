@testable import CommandKit
import Foundation
import os
import Testing

/// Two devices, here and there, joined by an in-memory link.
@MainActor
private final class Peers {
    let here = CommandProcessor()
    let there = CommandProcessor()
    let heard = Recorder()
    private var connections: [CommandProcessor.Connection] = []

    /// - Parameter send: what the link does with each message from here, before it reaches there.
    init(
        relay: CommandProcessor.Relay = .everything,
        send: @escaping @MainActor (CommandMessage) throws -> Void = { _ in }
    ) {
        for processor in [here, there] {
            let name = processor === here ? "here" : "there"
            FunCommand.on(processor) { [heard] in heard.messages.append("\(name):\($0.command.message)") }
        }
        let fromHere = Self.connection(here)
        let fromThere = Self.connection(there)
        fromHere.startRelaying(relay) { message in
            try send(message)
            fromThere.receive(message)
        }
        fromThere.startRelaying(.everything) { fromHere.receive($0) }
        connections = [fromHere, fromThere]
    }

    private static func connection(_ processor: CommandProcessor) -> CommandProcessor.Connection {
        CommandProcessor.Connection(mode: .unknown, logger: Logger(subsystem: "CommandKitTests", category: "peers"), commandProcessor: processor)
    }
}

@MainActor
@Suite("Connection", .timeLimit(.minutes(1)))
struct ConnectionTests {
    @Test("a command posted on one device runs on the other, once, with no echo back")
    func noEcho() async {
        let peers = Peers()
        let atThere = peers.there.arrival(of: FunCommand.self)
        FunCommand(message: "one").postTo(peers.here)
        #expect(await atThere()?.message == "one")

        // a second command the other way round, behind any echo of the first
        let backHere = peers.here.arrival(of: FunCommand.self)
        FunCommand(message: "two").postTo(peers.there)
        #expect(await backHere()?.message == "two")
        #expect(peers.heard.messages == ["here:one", "there:one", "there:two", "here:two"])
    }

    @Test("a command invoked the moment the devices connect still reaches the other")
    func rightAway() async {
        let peers = Peers()
        let atThere = peers.there.arrival(of: FunCommand.self)
        await FunCommand(message: "first thing").invokeOn(peers.here)
        #expect(await atThere()?.message == "first thing")
    }

    @Test("a command that fails where it was posted is never sent")
    func failedStaysHome() async {
        let peers = Peers()
        FunCommand.on(peers.here) { if $0.command.message == "refused" { throw Refused() } }
        let atThere = peers.there.arrival(of: FunCommand.self)
        FunCommand(message: "refused").postTo(peers.here)
        FunCommand(message: "fine").postTo(peers.here)
        #expect(await atThere()?.message == "fine")
        #expect(peers.heard.messages == ["here:refused", "here:fine", "there:fine"])
    }

    @Test("a relay sends only the command types it names")
    func relayOnly() async {
        let peers = Peers(relay: .only([FunCommand.self]))
        TestCommand.on(peers.there) { [heard = peers.heard] in heard.messages.append("there:" + $0.command.message) }
        let atThere = peers.there.arrival(of: FunCommand.self)
        TestCommand(message: "kept home").postTo(peers.here)
        FunCommand(message: "sent").postTo(peers.here)
        #expect(await atThere()?.message == "sent")
        #expect(peers.heard.messages == ["here:sent", "there:sent"])
    }

    @Test("a device that does not know a command skips it and keeps listening")
    func unknownCommand() async {
        let peers = Peers()
        TestCommand.on(peers.here) { _ in }
        let everythingThere = peers.there.subscribe()
        TestCommand(message: "a stranger there").postTo(peers.here)
        FunCommand(message: "known").postTo(peers.here)
        var processedThere: [TypeNamed.TypeName] = []
        for await message in everythingThere {
            processedThere.append(message.commandTypeName)
            if message.commandTypeName == FunCommand.typeName { break }
        }
        #expect(!processedThere.contains(TestCommand.typeName))
        #expect(peers.heard.messages == ["here:known", "there:known"])
    }

    @Test("a send that fails does not stop the ones after it")
    func failedSend() async {
        let peers = Peers { message in
            if (try? JSONDecoder().decode(FunCommand.self, from: message.commandData))?.message == "lost" { throw Refused() }
        }
        let atThere = peers.there.arrival(of: FunCommand.self)
        FunCommand(message: "lost").postTo(peers.here)
        FunCommand(message: "found").postTo(peers.here)
        #expect(await atThere()?.message == "found")
    }

    @Test("only the device that posted a command can undo it")
    func undoStaysHome() async throws {
        let peers = Peers()
        let undoHere = UndoManager(), undoThere = UndoManager()
        peers.here.undoManager = undoHere
        peers.there.undoManager = undoThere
        let atThere = peers.there.arrival(of: FunCommand.self)
        try await FunCommand(message: "mine").perform(on: peers.here)
        _ = await atThere()
        #expect(undoHere.canUndo)
        #expect(!undoThere.canUndo)
    }

    @Test("bytes that are not a message are skipped, and the next message still lands")
    func undecodable() async throws {
        let there = CommandProcessor()
        let connection = CommandProcessor.Connection(mode: .unknown, logger: Logger(), commandProcessor: there)
        let arrived = there.arrival(of: FunCommand.self)
        connection.receive(Data("not a message".utf8))
        let message = try CommandMessage(
            commandTypeName: FunCommand.typeName,
            commandData: there.codec.encode(FunCommand(message: "a message")),
            commandHeader: CommandHeader(postedTo: CommandProcessor().id)
        )
        try connection.receive(message.encoded())
        #expect(await arrived()?.message == "a message")
    }

    @Test("a connection keeps the mode it was made with")
    func mode() {
        let modes: [CommandProcessor.Connection.Mode] = [.unknown, .host, .participant]
        for mode in modes {
            let connection = CommandProcessor.Connection(mode: mode, logger: Logger(), commandProcessor: CommandProcessor())
            #expect(connection.mode == mode)
        }
    }
}
