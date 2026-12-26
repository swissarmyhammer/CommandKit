# CommandKit

Commands as plain data, handled anywhere, undone for free, and shared between devices.

```swift
import CommandKit

struct Rename: UndoableCommand {
    let from: String
    let to: String
    var undoCommand: any Command { Rename(from: to, to: from) }
}

let processor = CommandProcessor()
processor.undoManager = undoManager

Rename.on(processor) { model.name = $0.command.to }

try await Rename(from: "Ada", to: "Grace").perform(on: processor)
undoManager.undo() // model.name is "Ada" again
```

- **Handlers** run in the order installed; one failing does not stop the rest.
  `perform` throws the first failure, and `failures()` reports every one.
- **Undo** is registered only once every handler succeeds. An undo or redo that
  fails moves nothing, so it can be tried again. `history()` /
  `restore(_:)` save the undo and redo stacks with a document.
- **Devices** share commands over SharePlay, with devices nearby, or over the
  Apple Watch link. Only a command whose every handler succeeded is sent, from
  `outgoing()`. `originOnly()` and `remoteOnly()` choose where a handler runs.

## Install

```swift
.package(url: "https://github.com/swissarmyhammer/CommandKit.git", branch: "main")
```

macOS, iOS, tvOS and watchOS 27.3 or later. Swift 6.

## Documentation

- [`AGENTS.md`](AGENTS.md): the guide for coding agents, and the quickest start for a
  person.
- [`Docs/undo.md`](Docs/undo.md): undo, redo and the saved history.
- [`Docs/nearby-devices.md`](Docs/nearby-devices.md): play with the devices around you.
