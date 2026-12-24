# Nearby Devices

Play together with the iPhones, iPads, Macs and Apple TVs around you, with no account and no shared Wi-Fi network.

## Overview

``CommandProcessor/NearbyConnection`` carries commands between devices with the Network framework. One device
hosts and advertises a Bonjour service. The others are participants: each one finds a host, joins it, and finds it
again on its own when the link drops. Devices find each other on the local network and over peer-to-peer Wi-Fi.

```swift
// the device that opens the table
let table = CommandProcessor.NearbyConnection(
    processor, serviceType: "dice", mode: .host,
    onJoin: { _ in friends += 1 },
    onLeave: { _ in friends -= 1 }
)

// a device that joins it
let seat = CommandProcessor.NearbyConnection(
    processor, serviceType: "dice", mode: .participant,
    onJoin: { _ in joined = true },
    onLeave: { _ in joined = false }
)
```

Keep the connection for as long as you play, and let it go to stop. `onJoin` and `onLeave` are called as each
device comes and goes, in that order. A participant has only one device to hear from, its host.

Like every ``CommandProcessor/Connection``, a nearby connection sends only the commands posted on this device whose
every handler succeeded, from ``CommandProcessor/outgoing()``. The host also passes on what each participant sends to
all the other participants, so everyone at the table hears everyone else. Nothing comes back to the device that sent
it. Each command travels as an encoded ``CommandMessage``, behind a 4-byte length, so a message of any size arrives
whole.

### Info.plist

List the service and say why the app looks for devices nearby. Without these keys, the system never shows the
local network prompt, and nothing is found. For a `serviceType` of `dice`:

```xml
<key>NSBonjourServices</key>
<array>
    <string>_dice._tcp</string>
</array>
<key>NSLocalNetworkUsageDescription</key>
<string>Finds friends nearby to play with.</string>
```

A service type is 1 to 15 letters, digits and hyphens, with at least one letter and no hyphen at either end.
Choose one that belongs to your app.

A sandboxed Mac app also needs the `com.apple.security.network.server` entitlement to host, and
`com.apple.security.network.client` to join.

### Who can join

Any device that runs your app nearby can join an open table, just as anyone can sit down at a table in a café.
Commands travel unencrypted over the local link, so do not send anything private in them.

### Apple Watch

watchOS keeps low-level networking for audio streaming apps, and has no peer-to-peer Wi-Fi, so
``CommandProcessor/NearbyConnection`` is not on watchOS. Connect a watch to its iPhone with
`CommandProcessor.WatchConnection`, on iOS and watchOS, and the iPhone plays nearby for both.
