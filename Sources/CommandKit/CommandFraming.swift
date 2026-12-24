#if canImport(Network) && !os(watchOS)
    import Foundation
    import Network

    /// Splits a TCP byte stream back into the messages that were sent, one ``CommandMessage`` each.
    ///
    /// Each message goes out behind its length, a big-endian `UInt32`, so a message of any size up to
    /// 4 GiB arrives whole, however the network breaks it up or runs messages together.
    final class CommandFraming: NWProtocolFramerImplementation {
        static let label = "CommandKit"
        static let definition = NWProtocolFramer.Definition(implementation: CommandFraming.self)

        /// The bytes in front of each message, telling how many follow.
        private static let headerSize = MemoryLayout<UInt32>.size

        /// Framing to put on top of TCP in a connection's protocol stack.
        static var options: NWProtocolFramer.Options {
            NWProtocolFramer.Options(definition: definition)
        }

        /// What a send names to have its content framed as one message.
        static var context: NWConnection.ContentContext {
            NWConnection.ContentContext(identifier: label, metadata: [NWProtocolFramer.Message(definition: definition)])
        }

        init(framer _: NWProtocolFramer.Instance) {}

        func start(framer _: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .ready }
        func wakeup(framer _: NWProtocolFramer.Instance) {}
        func stop(framer _: NWProtocolFramer.Instance) -> Bool { true }
        func cleanup(framer _: NWProtocolFramer.Instance) {}

        func handleOutput(framer: NWProtocolFramer.Instance, message _: NWProtocolFramer.Message, messageLength: Int, isComplete _: Bool) {
            guard let length = UInt32(exactly: messageLength) else {
                framer.markFailed(error: .posix(.EMSGSIZE))
                return
            }
            framer.writeOutput(data: withUnsafeBytes(of: length.bigEndian) { Data($0) })
            do {
                try framer.writeOutputNoCopy(length: messageLength)
            } catch {
                framer.markFailed(error: .posix(.EIO))
            }
        }

        func handleInput(framer: NWProtocolFramer.Instance) -> Int {
            while true {
                var length: Int?
                let parsed = framer.parseInput(minimumIncompleteLength: Self.headerSize, maximumLength: Self.headerSize) { buffer, _ in
                    guard let buffer, buffer.count >= Self.headerSize else { return 0 }
                    length = Int(UInt32(bigEndian: buffer.loadUnaligned(as: UInt32.self)))
                    return Self.headerSize
                }
                // not even a whole header yet: wake when there is one
                guard parsed, let length else { return Self.headerSize }
                let message = NWProtocolFramer.Message(definition: Self.definition)
                // the body is still on its way; the framer delivers it once it all arrives
                guard framer.deliverInputNoCopy(length: length, message: message, isComplete: true) else { return 0 }
            }
        }
    }
#endif
