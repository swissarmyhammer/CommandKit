@testable import CommandKit
import Foundation
import XCTest

final class CodecTests: XCTestCase {
    func testEncodingCommand() throws {
        // given a codec
        let codec = TypeNamedCodec()
        // and a command
        let command = TestCommand()
        // then generate data
        let data = try codec.encode(command)
        XCTAssertNotNil(data)
    }

    func testRoundTripCommand() throws {
        // given a codec
        let codec = TypeNamedCodec()
        // and a command
        let command = TestCommand()
        // when we  generate data
        let data = try codec.encode(command)
        // and decode it back
        let readBack = try codec.decode(data) as! TestCommand
        // then we have a matching instance
        XCTAssertEqual(command, readBack)
    }

    func testTypeNamedRoundTripCommand() throws {
        // given a codec
        let codec = TypeNamedCodec()
        // and a command
        let command = TestCommand()
        // when we  generate data
        let data = try codec.encode(command)
        // and decode it back
        let readBack = try codec.decode(typeName: TestCommand.typeName, data: data) as! TestCommand
        // then we have a matching instance
        XCTAssertEqual(command, readBack)
    }
}
