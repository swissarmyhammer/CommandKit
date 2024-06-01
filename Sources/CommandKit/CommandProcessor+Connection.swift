import Foundation
import Observation
import os

public extension CommandProcessor {
    /// Network command processors on different user's devices.
    @Observable
    class Connection: NSObject {
        public enum Mode: Codable {
            case unknown
            case host
            case participant
        }

        public let mode: Mode
        let logger: Logger
        let commandProcessor: CommandProcessor

        public init(mode: Mode, logger: Logger, commandProcessor: CommandProcessor) {
            self.mode = mode
            self.logger = logger
            self.commandProcessor = commandProcessor
        }
    }
}
