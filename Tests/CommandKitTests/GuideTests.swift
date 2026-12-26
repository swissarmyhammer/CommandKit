import CommandKit
import SwiftUI
import Testing

// The listing of `AGENTS.md`: change both in one commit.

/// What to do, as data. It holds both values, so that it can be undone.
struct RenamePlayer: UndoableCommand {
    let from: String
    let to: String
    var undoCommand: any Command { RenamePlayer(from: to, to: from) }
}

/// The model installs the handlers, one time.
@MainActor
@Observable
final class Player {
    var name = "Ada"

    init(_ processor: CommandProcessor) {
        RenamePlayer.on(processor) { [weak self] in self?.name = $0.command.to }
    }
}

struct PlayerView: View {
    let player: Player
    let processor: CommandProcessor
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        // The field never writes the model: each change posts a command.
        CommandBindingProvider(
            player, bindTo: \.name,
            wrappedView: { name in TextField("Name", text: name) },
            onChangeCommand: { RenamePlayer(from: $0.oldValue, to: $0.newValue) },
            processor
        )
        .onChange(of: undoManager, initial: true) { processor.undoManager = undoManager }
    }
}

/// The listing of the guide does what the guide says.
@MainActor
struct GuideTests {
    @Test func theCommandOfTheGuideRunsAndUndoes() async throws {
        let processor = CommandProcessor()
        let undoManager = UndoManager()
        processor.undoManager = undoManager
        let player = Player(processor)

        try await RenamePlayer(from: "Ada", to: "Grace").perform(on: processor)
        #expect(player.name == "Grace")

        undoManager.undo()
        await processor.settle()
        #expect(player.name == "Ada")
    }
}
