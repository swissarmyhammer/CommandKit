@testable import CommandKit
import Foundation
import Testing

@MainActor
@Suite("CommandProcessor")
struct CommandProcessorTests {
    let processor = CommandProcessor()
    let recorder = Recorder()

    @Test("subscribers hear every processed command")
    func messages() async throws {
        let stream = processor.subscribe()
        let posted = TestCommand(message: "hello")
        posted.postTo(processor)
        let heard = try #require(await first(stream))
        #expect(try heard.asCommand(processor.codec) as? TestCommand == posted)
    }

    @Test("every subscriber hears the same command")
    func everySubscriber() async throws {
        let streams = [processor.subscribe(), processor.subscribe(), processor.subscribe()]
        await TestCommand(message: "all").invokeOn(processor)
        for stream in streams {
            let heard = try #require(await first(stream))
            #expect(try heard.asCommand(processor.codec) as? TestCommand == TestCommand(message: "all"))
        }
    }

    @Test("subscriptions end when their processor goes away", .timeLimit(.minutes(1)))
    func subscriptionsEnd() async throws {
        var processor: CommandProcessor? = CommandProcessor()
        let messages = try #require(processor?.subscribe())
        let failures = try #require(processor?.failures())
        processor = nil
        #expect(await first(messages) == nil)
        #expect(await first(failures) == nil)
    }

    @Test(
        "only a command posted here whose every handler succeeded goes out to other devices",
        arguments: [true, false], [true, false]
    )
    func outgoing(local: Bool, succeeds: Bool) async throws {
        let outgoing = processor.outgoing()
        TestCommand.on(processor) { if $0.command.message == "refused" { throw Refused() } }
        let command = TestCommand(message: succeeds ? "fine" : "refused")
        if local {
            await command.invokeOn(processor)
        } else {
            processor.forward(command: command, header: .init(postedTo: CommandProcessor.ID()))
        }
        // a marker behind it, which is posted here and succeeds, so it always goes out
        await processor.settle()
        let sent = try #require(await first(outgoing))
        #expect(sent.commandTypeName == (local && succeeds ? TestCommand.typeName : Settled.typeName))
    }

    @Test("subscribers hear a command that failed, so a view can show where things stand")
    func failedIsHeard() async throws {
        let stream = processor.subscribe()
        TestCommand.on(processor) { _ in throw Refused() }
        await TestCommand(message: "refused").invokeOn(processor)
        #expect(try #require(await first(stream)).commandTypeName == TestCommand.typeName)
    }

    @Test("invoke runs handlers before returning")
    func handler() async {
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages == ["test"])
    }

    @Test("posted commands are processed in posting order")
    func ordering() async {
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        for i in 0 ..< 50 {
            TestCommand(message: "\(i)").postTo(processor)
        }
        await processor.settle()
        #expect(recorder.messages == (0 ..< 50).map { "\($0)" })
    }

    @Test("commands posted from many tasks at once are each handled exactly once")
    func concurrentPosts() async {
        let processor = processor
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        await withTaskGroup { group in
            for i in 0 ..< 100 {
                group.addTask { await TestCommand(message: "\(i)").postTo(processor) }
            }
        }
        await processor.settle()
        #expect(recorder.messages.sorted() == (0 ..< 100).map { "\($0)" }.sorted())
    }

    @Test("a handler may invoke another command inline")
    func reentrant() async {
        FunCommand.on(processor) { _ in
            recorder.messages.append("outer begins")
            await TestCommand(message: "inner").invokeOn(processor)
            recorder.messages.append("outer ends")
        }
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        await FunCommand().invokeOn(processor)
        #expect(recorder.messages == ["outer begins", "inner", "outer ends"])
    }

    @Test("a command posted by a handler waits its turn")
    func postedFromHandler() async {
        FunCommand.on(processor) { _ in
            recorder.messages.append("outer begins")
            TestCommand(message: "posted").postTo(processor)
            recorder.messages.append("outer ends")
        }
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        await FunCommand().invokeOn(processor)
        #expect(recorder.messages == ["outer begins", "outer ends"])
        await processor.settle()
        #expect(recorder.messages == ["outer begins", "outer ends", "posted"])
    }

    @Test("a command with no handlers is still heard by subscribers")
    func unhandled() async throws {
        let stream = processor.subscribe()
        await TestCommand(message: "nobody home").invokeOn(processor)
        let heard = try #require(await first(stream))
        #expect(heard.commandTypeName == TestCommand.typeName)
    }

    @Test("a command that cannot be encoded still runs, and subscribers skip it")
    func unencodable() async throws {
        let stream = processor.subscribe()
        UnencodableCommand.on(processor) { _ in recorder.messages.append("ran") }
        await UnencodableCommand().invokeOn(processor)
        await TestCommand(message: "next").invokeOn(processor)
        #expect(recorder.messages == ["ran"])
        let heard = try #require(await first(stream))
        #expect(heard.commandTypeName == TestCommand.typeName)
    }

    @Test("undo then redo")
    func undoRedo() async throws {
        let document = Document()
        try await document.add("fun")
        #expect(document.words == ["fun"])

        #expect(document.undoManager.canUndo)
        await document.undo()
        #expect(document.words.isEmpty)
        #expect(document.undoManager.canRedo)

        await document.redo()
        #expect(document.words == ["fun"])
    }

    @Test("remote commands never register local undo")
    func remoteNoUndo() async {
        let undoManager = UndoManager()
        processor.undoManager = undoManager
        FunCommand.on(processor) { recorder.messages.append($0.command.message) }
        processor.forward(command: FunCommand(), header: .init(postedTo: CommandProcessor.ID()))
        await processor.settle()
        #expect(recorder.messages == ["fun"])
        #expect(!undoManager.canUndo)
    }

    @Test("the main processor runs what is posted, invoked and performed on it")
    func main() async throws {
        let recorder = recorder
        let handler = MainCommand.on { recorder.messages.append($0.command.message) }
        defer { handler.off() }
        MainCommand(message: "posted").post()
        await MainCommand(message: "invoked").invoke()
        try await MainCommand(message: "performed").perform()
        await CommandProcessor.main.settle()
        #expect(recorder.messages.sorted() == ["invoked", "performed", "posted"])
    }
}

/// Used only on ``CommandProcessor/main``, which every test shares.
private struct MainCommand: Command {
    let message: String
}
