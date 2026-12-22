@testable import CommandKit
import Foundation
import Testing

@Suite("TypeNamedCodec")
struct TypeNamedCodecTests {
    @Test("round trips by scanning registered types")
    func roundTrip() throws {
        let codec = TypeNamedCodec()
        let data = try codec.encode(TestCommand(message: "scan"))
        #expect(try codec.decode(data) as? TestCommand == TestCommand(message: "scan"))
    }

    @Test("round trips by type name")
    func typeNamedRoundTrip() throws {
        let codec = TypeNamedCodec()
        let data = try codec.encode(TestCommand(message: "named"))
        #expect(try codec.decode(typeName: TestCommand.typeName, data: data) as? TestCommand == TestCommand(message: "named"))
    }

    @Test("unregistered names are reported")
    func unregistered() {
        let codec = TypeNamedCodec()
        #expect(throws: TypeNamedCodec.Errors.self) {
            try codec.decode(typeName: .init("Nope"), data: Data())
        }
    }

    @Test("messages decode back into commands")
    func message() throws {
        let codec = TypeNamedCodec()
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
}
