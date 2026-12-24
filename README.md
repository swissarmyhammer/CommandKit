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

## Nearby devices

`NearbyConnection` plays with the iPhones, iPads, Macs and Apple TVs around you,
over the local network and peer-to-peer Wi-Fi, with the Network framework. One
device hosts; the others join it, and find it again when the link drops.

```swift
let table = CommandProcessor.NearbyConnection(
    processor, serviceType: "dice", mode: .host, // or .participant
    onJoin: { _ in friends += 1 },
    onLeave: { _ in friends -= 1 }
)
```

Each app lists its service in Info.plist, and says why it looks nearby:

```xml
<key>NSBonjourServices</key>
<array>
    <string>_dice._tcp</string>
</array>
<key>NSLocalNetworkUsageDescription</key>
<string>Finds friends nearby to play with.</string>
```

A sandboxed Mac app also needs the `com.apple.security.network.server` and
`com.apple.security.network.client` entitlements. watchOS has no nearby play;
a watch plays through its iPhone with `WatchConnection`. The *Nearby Devices*
article in the documentation has the rest.

macOS, iOS, tvOS and watchOS 27.3 or later. Swift 6.

## Testing

```sh
swift test                              # every test, on macOS
Scripts/test-examples.sh coverage       # the same, with a per-file line and region coverage report
Scripts/test-examples.sh iOS            # on an iOS simulator; also tvOS and watchOS
```

Each simulator leg makes its own simulator, named `CommandKit <platform>`, at
the minimum OS the package declares.

CI runs the shared
[swissarmyhammer Swift CI](https://github.com/swissarmyhammer/workflows): the
unit tests on every push to `main`, then each leg of `Scripts/test-examples.sh`.
