@testable import CommandKit
import Foundation
import Testing

/// Which processors a handler asks to run on.
enum Constraint: String, CaseIterable, Sendable {
    case always, originOnly, remoteOnly

    @MainActor
    func apply(_ handler: CommandHandler<TestCommand>.SingleHandler) {
        switch self {
        case .always: break
        case .originOnly: handler.originOnly()
        case .remoteOnly: handler.remoteOnly()
        }
    }

    func runs(onOrigin: Bool) -> Bool {
        switch self {
        case .always: true
        case .originOnly: onOrigin
        case .remoteOnly: !onOrigin
        }
    }
}

@MainActor
@Suite("CommandHandler")
struct CommandHandlerTests {
    let processor = CommandProcessor()
    let recorder = Recorder()

    /// Process one command, posted here or on another device.
    private func process(_ command: TestCommand, onOrigin: Bool) async {
        if onOrigin {
            await command.invokeOn(processor)
        } else {
            processor.forward(command: command, header: .init(postedTo: CommandProcessor.ID()))
            await processor.settle()
        }
    }

    @Test("a handler runs where its constraint says", arguments: Constraint.allCases, [true, false])
    func constraint(_ constraint: Constraint, onOrigin: Bool) async {
        constraint.apply(TestCommand.on(processor) { recorder.messages.append($0.command.message) })
        TestCommand.on(processor) { _ in recorder.messages.append("unconstrained") }
        await process(TestCommand(message: "constrained"), onOrigin: onOrigin)
        #expect(recorder.messages == (constraint.runs(onOrigin: onOrigin) ? ["constrained"] : []) + ["unconstrained"])
    }

    @Test("a handler knows whether it runs where the command was posted", arguments: [true, false])
    func onOrigin(_ onOrigin: Bool) async {
        var seen: [Bool] = []
        TestCommand.on(processor) { seen.append(contentsOf: [$0.onOrigin, $0.wasCommandStartedLocally]) }
        await process(TestCommand(), onOrigin: onOrigin)
        #expect(seen == [onOrigin, onOrigin])
    }

    @Test("a command in process becomes a message that carries it and its header")
    func asMessage() async throws {
        var message: CommandMessage?
        TestCommand.on(processor) { message = try $0.asMessage(processor.codec) }
        await TestCommand(message: "carried").invokeOn(processor)
        let carried = try #require(message)
        #expect(carried.commandHeader.postedToCommandProcessorID == processor.id)
        #expect(try carried.asCommand(processor.codec) as? TestCommand == TestCommand(message: "carried"))
    }

    #if DEBUG
        @Test("the header records where the command was posted")
        func source() async throws {
            var source: CommandKit.SourceLocation?
            TestCommand.on(processor) { source = $0.header.commandSource }
            let line: UInt32 = #line + 1
            await TestCommand().invokeOn(processor)
            let location = try #require(source)
            #expect("\(location)" == "\(#fileID):\(line)")
            #expect(location.debugDescription == location.description)
        }
    #endif

    @Test("a handler turned off stops, and turning it off twice does nothing")
    func off() async {
        let installed: any InstalledCommandHandler = TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        TestCommand.on(processor) { _ in recorder.messages.append("other") }
        installed.off()
        installed.off()
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages == ["other"])
    }

    @Test("a handler turned off by its command type stops")
    func offByType() async {
        let handler = TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        TestCommand.off(processor, handler)
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages.isEmpty)
    }

    @Test("turning off all handlers of a type leaves other types alone")
    func offAll() async {
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        TestCommand.on(processor) { recorder.messages.append($0.command.message) }
        FunCommand.on(processor) { recorder.messages.append($0.command.message) }
        TestCommand.offAll(processor)
        await TestCommand().invokeOn(processor)
        await FunCommand().invokeOn(processor)
        #expect(recorder.messages == ["fun"])
    }

    @Test("every handler for a type runs, in the order installed")
    func multipleHandlers() async {
        TestCommand.on(processor) { recorder.messages.append("a:" + $0.command.message) }
        TestCommand.on(processor) { recorder.messages.append("b:" + $0.command.message) }
        await TestCommand().invokeOn(processor)
        #expect(recorder.messages == ["a:test", "b:test"])
    }

    @Test("a handler installed while handling runs from the next command on")
    func installedWhileHandling() async {
        var installed = false
        TestCommand.on(processor) { _ in
            guard !installed else { return }
            installed = true
            TestCommand.on(processor) { recorder.messages.append("late:" + $0.command.message) }
        }
        await TestCommand(message: "first").invokeOn(processor)
        await TestCommand(message: "second").invokeOn(processor)
        #expect(recorder.messages == ["late:second"])
    }

    @Test("each processor has its own handlers")
    func separateProcessors() async {
        let other = CommandProcessor()
        TestCommand.on(processor) { recorder.messages.append("here:" + $0.command.message) }
        TestCommand.on(other) { recorder.messages.append("there:" + $0.command.message) }
        await TestCommand().invokeOn(other)
        #expect(recorder.messages == ["there:test"])
    }
}
