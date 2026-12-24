@testable import CommandKit
import Observation
import SwiftUI
import Testing

@MainActor
@Observable
final class Profile {
    var name = "Ada"
}

/// What a person asked the name to become.
struct Rename: Command, Equatable {
    let from: String
    let to: String
}

@MainActor
@Suite("CommandBindingProvider")
struct CommandBindingProviderTests {
    let processor = CommandProcessor()
    let profile = Profile()

    private func provider(onChange: CommandBindingProvider<Profile, String, Text>.ChangeCommandClosure?) -> CommandBindingProvider<Profile, String, Text> {
        CommandBindingProvider(profile, bindTo: \.name, wrappedView: { Text($0.wrappedValue) }, onChangeCommand: onChange, processor)
    }

    private func renameCommand(_ change: CommandBindingProvider<Profile, String, Text>.ChangeTuple) -> any Command {
        Rename(from: change.oldValue, to: change.newValue)
    }

    /// Everything renamed on the processor once every posted command has run.
    private func renamed(_ change: () -> Void) async -> [Rename] {
        var renames: [Rename] = []
        let handler = Rename.on(processor) { renames.append($0.command) }
        change()
        await processor.settle()
        handler.off()
        return renames
    }

    @Test("the binding reads the observed value")
    func reads() {
        let binding = provider(onChange: renameCommand).interceptedBinding
        #expect(binding.wrappedValue == "Ada")
        profile.name = "Grace"
        #expect(binding.wrappedValue == "Grace")
    }

    @Test("a change posts the command built from the old and new values, and leaves the change to its handler")
    func changePosts() async {
        let binding = provider(onChange: renameCommand).interceptedBinding
        let renames = await renamed { binding.wrappedValue = "Grace" }
        #expect(renames == [Rename(from: "Ada", to: "Grace")])
        #expect(profile.name == "Ada")
    }

    @Test("setting the value it already has posts nothing")
    func sameValue() async {
        let binding = provider(onChange: renameCommand).interceptedBinding
        let renames = await renamed { binding.wrappedValue = "Ada" }
        #expect(renames.isEmpty)
    }

    @Test("with no change command, a change posts nothing")
    func noCommand() async {
        let binding = provider(onChange: nil).interceptedBinding
        let renames = await renamed { binding.wrappedValue = "Grace" }
        #expect(renames.isEmpty)
    }

    @Test("the view it wraps edits through the command, not around it")
    func wrappedViewBinding() async throws {
        var shown: Binding<String>?
        let provider = CommandBindingProvider(profile, bindTo: \.name, wrappedView: { binding in
            shown = binding
            return Text(binding.wrappedValue)
        }, onChangeCommand: renameCommand, processor)
        _ = provider.body
        let binding = try #require(shown)
        let renames = await renamed { binding.wrappedValue = "Grace" }
        #expect(renames == [Rename(from: "Ada", to: "Grace")])
    }
}
