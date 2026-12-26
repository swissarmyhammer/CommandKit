# CommandKit: guide for agents

Commands as plain data for SwiftUI apps: handled anywhere, undone, and shared between
devices. macOS, iOS, tvOS and watchOS 27.3. This file is the documentation of the kit:
read it before you use or change the kit. There is no documentation site and no
documentation check. For more, read in this order:

1. [`Docs/undo.md`](Docs/undo.md): undo, redo and the saved history.
2. [`Docs/nearby-devices.md`](Docs/nearby-devices.md): play with devices nearby, and the
   `Info.plist` keys that it needs.
3. The `///` comments of the source, which are correct for each public symbol. Start with
   `CommandProcessor`.

The rules that all our Swift packages share are in
[`../workflows/AGENTS.md`](../workflows/AGENTS.md). Follow them too.

This kit is not the command system of EditorKit. For keys, menus and a command palette,
use `EditorCommands` of EditorKit.

## The idea

```
Command (data) → CommandProcessor → each handler, in order → undo step
                        ↑                                  → outgoing() → other devices
                        └──────────── forward ←──────────────────────────┘
```

Think of a terminal. The command line is a `Command`: a name and its arguments. The
program that runs is a handler. The shell is the `CommandProcessor`.

- **A command holds data and no logic.** It is `Codable` and `Sendable`, so it can go to a
  different device or into a file.
- **A command can have many handlers.** They run on the main actor, in the order that you
  installed them. When one throws, the others still run.
- **Only a success counts.** A command that fails makes no undo step and goes to no other
  device.

## Use the kit in an app

Add `https://github.com/swissarmyhammer/CommandKit.git` with `branch: "main"`, and link the
product `CommandKit`. This is a full use:

```swift
import CommandKit
import SwiftUI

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
```

`Tests/CommandKitTests/GuideTests.swift` compiles and runs this listing. When the app has
one processor, leave the argument out: each call then uses `CommandProcessor.main`.

### Where to go for each task

| To do this | Use |
| --- | --- |
| Run a command and return at once | `command.post()`, or `command.postTo(processor)`. Posted commands run one at a time, in order |
| Run a command and wait for its handlers | `await command.invoke()`, or `invokeOn(_:)` |
| Run a command and get its error | `try await command.perform(on:)` |
| Install a handler | `MyCommand.on(processor) { $0.command … }` |
| Remove a handler | `off()` of the handler that `on` returns |
| Change a model from a control | `CommandBindingProvider` |
| Make a command undoable | Adopt `UndoableCommand`, and set `undoManager` of the processor |
| Do a batch with no undo | `post(disableUndo: true)` |
| Save and restore the undo steps | `history()` and `restore(_:)` |
| Tell the person what failed | `for await failure in processor.failures()` |
| Hear each command that runs | `subscribe()` |
| Run a handler only here, or only on the others | `.originOnly()`, `.remoteOnly()` on the handler |
| Share over SharePlay | `CommandProcessor.GroupSessionConnection` |
| Share with devices nearby | `CommandProcessor.NearbyConnection` |
| Share between an iPhone and its watch | `CommandProcessor.WatchConnection`, with a narrow `Relay` |
| Send only some commands | `Relay.only([MyCommand.self])` |
| Write a transport of your own | Send what `outgoing()` yields, and give what arrives to `forward(command:header:)` |
| Keep a frequent command out of the log | Adopt `UnloggedCommand` |

### What goes wrong

- **Undo does nothing, and there is no error.** The processor has no `undoManager`, or a
  handler threw. Listen to `failures()`.
- **The app stops when a second command registers.** Two types have one name, such as
  `Dice.Roll` and `Coin.Roll`. The name goes over the network without the module and the
  outer type, so each name must be one type.
- **A command from a different device does not arrive, or `restore(_:)` throws.** No
  handler is installed for its type here, so the codec does not know the type. Install the
  handlers first.
- **A handler runs two times.** It was installed two times. Install it in the model, not
  in a view: SwiftUI makes a view again and again.
- **A slider makes many undo steps.** Show the value as a preview while the drag runs, and
  post one command at the end.
- **A handler that posts a command and waits for its effect sees none.** `post` puts the
  command in the queue. In a handler, use `invoke`.
- **Nothing is found nearby.** The `Info.plist` has no `NSBonjourServices` or no
  `NSLocalNetworkUsageDescription`, or a sandboxed Mac app has no network entitlement.
- **The connection stops at once.** Nothing holds it. Keep it for as long as you play.
- **A secret goes over the local link.** Nearby commands are not encrypted, and each
  device that runs the app can join.

## Change the kit

| Files of `Sources/CommandKit` | Hold |
| --- | --- |
| `Command.swift`, `Command+*.swift` | The protocols, and the calls on a command |
| `CommandProcessor.swift`, `CommandHandler.swift` | The queue, the handlers, undo and the streams |
| `CommandHistory.swift` | The undo steps as data |
| `CommandProcessor+Connection.swift` and the other `CommandProcessor+*.swift` | `Connection` and its three transports |
| `CommandMessage.swift`, `CommandFraming.swift`, `TypeNamedCodec.swift` | The form of a command on the wire |
| `CommandBindingProvider.swift` | The binding for SwiftUI |

Rules that the compiler does not check:

- An undo registers its redo in the same call, before the command runs. If not, the
  `UndoManager` removes the redo stack.
- A connection sends only what `outgoing()` yields. It never sends again a command that
  came from a different device; only the host of a nearby connection passes them on.
- All transports that carry bytes use the one encoding of `CommandMessage`.
- A file for one platform is inside `#if canImport(…)`. The package builds on all four
  platforms.
- When an API changes, change each caller. No deprecated alias and no shim.
- When you change the public API or a behavior, change its `///` comment, its page in
  `Docs/` and this file in the same commit.

## Tests

| Run | When |
| --- | --- |
| `swift test` | Each change. All the tests, on macOS, in about a second |
| `Scripts/test-examples.sh iOS` | A change of a connection or of a `#if`. Also `tvOS` and `watchOS` |
| `Scripts/test-examples.sh coverage` | To see which lines have no test |

Each simulator run makes its own simulator, named `CommandKit <platform>`, at the lowest
OS that the package declares. A test does not wait on a clock: use `settle()` and
`arrival(of:)` of `Tests/CommandKitTests/Fixtures.swift`.
