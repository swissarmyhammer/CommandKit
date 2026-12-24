@testable import CommandKit
import Foundation
import Testing

/// Codable and named, but not a command.
private struct Note: Codable, Sendable, TypeNamed {
    var text = "not a command"
}

@Suite("TypeNamedCodec")
struct TypeNamedCodecTests {
    let codec = TypeNamedCodec()

    @Test("round trips by scanning registered types")
    func roundTrip() throws {
        let data = try codec.encode(TestCommand(message: "scan"))
        #expect(try codec.decode(data) as? TestCommand == TestCommand(message: "scan"))
    }

    @Test("round trips by type name")
    func typeNamedRoundTrip() throws {
        let data = try codec.encode(TestCommand(message: "named"))
        #expect(try codec.decode(typeName: TestCommand.typeName, data: data) as? TestCommand == TestCommand(message: "named"))
    }

    @Test("unregistered names are reported")
    func unregistered() {
        let error = #expect(throws: TypeNamedCodec.Errors.self) {
            try codec.decode(typeName: .init("Nope"), data: Data())
        }
        guard case let .NoCodecRegistered(typeName) = error else {
            Issue.record("expected NoCodecRegistered, got \(String(describing: error))")
            return
        }
        #expect(typeName == "Nope")
    }

    @Test("data that is not the named type is reported", arguments: [Data(), Data("{}".utf8), Data("[1, 2]".utf8)])
    func undecodable(data: Data) {
        codec.register(Note.self)
        let error = #expect(throws: TypeNamedCodec.Errors.self) { try codec.decode(typeName: Note.typeName, data: data) }
        guard case .CouldNotDecode = error else {
            Issue.record("expected CouldNotDecode, got \(String(describing: error))")
            return
        }
    }

    @Test("data that no registered type can read is reported")
    func scanFindsNothing() {
        codec.register(TestCommand.self)
        let error = #expect(throws: TypeNamedCodec.Errors.self) { try codec.decode(Data("[]".utf8)) }
        guard case .CouldNotDecode = error else {
            Issue.record("expected CouldNotDecode, got \(String(describing: error))")
            return
        }
    }

    @Test("data more than one registered type can read is reported, not guessed")
    func scanIsAmbiguous() {
        codec.register(TestCommand.self)
        codec.register(FunCommand.self)
        let error = #expect(throws: TypeNamedCodec.Errors.self) { try codec.decode(Data(#"{"message": "which?"}"#.utf8)) }
        guard case let .Ambiguous(typeNames) = error else {
            Issue.record("expected Ambiguous, got \(String(describing: error))")
            return
        }
        #expect(Set(typeNames) == [TestCommand.typeName, FunCommand.typeName])
    }

    #if os(macOS)
        @Test("two types with one name stop the app when the second registers")
        func sameName() async {
            await #expect(processExitsWith: .failure) {
                let codec = TypeNamedCodec()
                codec.register(Dice.Roll.self)
                codec.register(Coin.Roll.self)
            }
        }
    #endif

    @Test("registering one type again is harmless")
    func registerTwice() throws {
        codec.register(TestCommand.self)
        codec.register(TestCommand.self)
        #expect(try codec.decode(typeName: TestCommand.typeName, data: codec.encode(TestCommand())) as? TestCommand == TestCommand())
    }

    @Test("a value JSON cannot hold is reported with its type")
    func unencodable() {
        let error = #expect(throws: TypeNamedCodec.Errors.self) { try codec.encode(UnencodableCommand()) }
        guard case let .CouldNotEncode(typeName) = error else {
            Issue.record("expected CouldNotEncode, got \(String(describing: error))")
            return
        }
        #expect(typeName == UnencodableCommand.typeName)
    }

    @Test("messages decode back into commands")
    func message() throws {
        let command = TestCommand(message: "wire")
        let message = try CommandMessage(
            commandTypeName: command.typeName,
            commandData: codec.encode(command),
            commandHeader: .init(postedTo: .init())
        )
        let wire = try JSONEncoder().encode(message)
        let back = try JSONDecoder().decode(CommandMessage.self, from: wire)
        #expect(try back.asCommand(codec) as? TestCommand == command)
    }

    @Test("a message carrying something that is not a command is reported")
    func messageOfNoCommand() throws {
        let message = try CommandMessage(commandTypeName: Note.typeName, commandData: codec.encode(Note()), commandHeader: .init(postedTo: .init()))
        let error = #expect(throws: TypeNamedCodec.Errors.self) { try message.asCommand(codec) }
        guard case .CouldNotDecode = error else {
            Issue.record("expected CouldNotDecode, got \(String(describing: error))")
            return
        }
    }

    @Test("a generic type is named with its arguments")
    func genericName() {
        #expect(Box<Int>.typeName != Box<String>.typeName)
        #expect(Box(value: 1).typeName == Box<Int>.typeName)
    }

    @Test("many tasks may register, encode and decode at once, off the main actor")
    func concurrent() async throws {
        let codec = codec
        try await withThrowingTaskGroup { group in
            for i in 0 ..< 200 {
                group.addTask {
                    let data = try i.isMultiple(of: 2)
                        ? codec.encode(TestCommand(message: "\(i)"))
                        : codec.encode(Box(value: i))
                    let typeName = i.isMultiple(of: 2) ? TestCommand.typeName : Box<Int>.typeName
                    let back = try codec.decode(typeName: typeName, data: data)
                    #expect((back as? TestCommand)?.message == "\(i)" || (back as? Box<Int>)?.value == i)
                }
            }
            try await group.waitForAll()
        }
    }

    @Test("each type keeps one visual tag, whoever asks")
    func visualTag() async {
        let tags = await withTaskGroup { group in
            for _ in 0 ..< 50 {
                group.addTask { TestCommand().visualTag }
            }
            return await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(tags == [TestCommand().visualTag])
        #expect(!TestCommand().visualTag.isEmpty)
    }
}

/// A generic command, to check generic names stay apart.
private struct Box<Value: Codable & Sendable>: Command {
    let value: Value
}

/// Two commands that share the simple name `Roll`.
enum Dice { struct Roll: Command {} }
enum Coin { struct Roll: Command {} }
