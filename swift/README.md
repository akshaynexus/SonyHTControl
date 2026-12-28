# SonyHTControl for Swift

Swift 5.10 or later. The library supports macOS 12, iOS 15, tvOS 15 and watchOS 8 or later. It uses Foundation and has no package dependencies.

## Install

Add the repository URL in Xcode under **File → Add Package Dependencies**, then add the **SonyHTControl** product to your app target. For SwiftPM, add the two entries to your existing manifest.

```swift
// Package dependencies
.package(url: "https://github.com/akshaynexus/SonyHTControl.git", from: "0.3.0")

// Target dependencies
.product(name: "SonyHTControl", package: "SonyHTControl")
```

The repository root contains the manifest. For a local checkout, use `.package(path: "../SonyHTControl")`.

## Connect and read

Pass an IPv4 address or an address and port. The default port is 10000. `SonyHTClient` is a Sendable value. You can supply a custom `URLSession` to its initializer and to discovery.

```swift
import SonyHTControl

func inspect(address: String) async throws {
    let speaker = try SonyHTClient(address: address)
    let device = try await speaker.identify()
    let state = try await speaker.read()
    print(device.id, device.name, device.address)
    print(state.playback?.title ?? state.source ?? "Idle")
    if let volume = state.volume { print(volume, "of", state.maxVolume) }
}
```

Keep the device ID alongside its address if you save rooms. The ID uses a hardware address or serial number when possible and falls back to the network address. Compare it with newly discovered devices after a DHCP change.

## Discover speakers

On macOS, iOS and tvOS, include a local network usage description and the Bonjour types in the app's Info.plist. Allow local networking for HTTP if your app's transport security policy requires it. Merge keys with existing dictionaries.

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Find and control home theater systems on your network.</string>
<key>NSBonjourServices</key>
<array>
    <string>_sonycast._tcp</string>
    <string>_googlecast._tcp</string>
</array>
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
</dict>
```

```swift
import SonyHTControl

#if os(macOS) || os(iOS) || os(tvOS)
func findSpeakers() async throws {
    for try await device in SonyHTClient.discover(timeout: 5) {
        print(device.name, device.address)
    }
}
#endif
```

The default five-second search browses Bonjour and, on macOS, Sony's ScalarWebAPI service over SSDP. It verifies each candidate on port 10000 and yields each identity once. Use manual addressing on watchOS, for custom ports or when multicast is blocked.

## Change a setting

Send one command at a time. The speaker decides which settings work on the current input. For example, [the HT-A9 locks sound modes on some inputs](https://helpguide.sony.net/ht/a9/v1/en/contents/TP1000029253.html).

```swift
import SonyHTControl

func selectCinema(on speaker: SonyHTClient) async throws {
    let state = try await speaker.read()
    if !state.isSoundModeLocked && state.soundModes.contains(.cinema) {
        try await speaker.send(.soundMode(.cinema))
    }
}
```

| State on `SonyHTState` | Example `SonyHTCommand` | Values |
| --- | --- | --- |
| `isPoweredOn`, `isMuted` | `.power(true)`, `.mute(false)` | Boolean |
| `volume`, `maxVolume` | `.volume(18)` | 0–100. Respect a lower reported maximum. |
| `subwooferLevel`, `rearSpeakerLevel` | `.subwooferLevel(5)`, `.rearSpeakerLevel(6)` | 0–12 |
| `avSyncMilliseconds` | `.avSyncMilliseconds(50)` | 0–300 ms, rounded to 25 ms |
| `immersiveAE`, `nightMode`, `voiceMode` | `.immersiveAE(true)`, `.nightMode(false)`, `.voiceMode(true)` | Boolean |
| `soundMode`, `soundModes`, `isSoundModeLocked` | `.soundMode(.cinema)` | `.auto`, `.cinema`, `.music`, `.standard` |
| `source`, `playback` | `.playback(.pause)` | `.previous`, `.play`, `.pause`, `.next`, `.stop`, `.scanForward`, `.scanBackward` |

Numeric commands are clamped to the ranges above. An unavailable setting is `nil`. A sleeping speaker can report power with no volume. Playback can include title, artist, album, a speaker-hosted thumbnail URL, playback state and supported actions. Check `state.playback?.actions.contains(.pause) == true` before sending pause. The `playPause` property suggests the action for the current playback state.

## Track timing and seeking

```swift
import SonyHTControl

func seekToThirtySeconds(_ speaker: SonyHTClient) async throws {
    guard let track = try await speaker.read().playback,
          let position = track.positionMilliseconds,
          let duration = track.durationMilliseconds, duration > 30_000 else { return }
    print(position, duration)
    try await speaker.send(.seek(milliseconds: 30_000))
}
```

A reported timeline does not guarantee that the input accepts seeking. An unsupported time is `nil`. See [playback notes](../PLAYBACK.md) for the tested AirPlay behavior.

### Optional Music fallback on macOS

Add the separate `SonyHTControlMusic` product to the app target and include an `NSAppleEventsUsageDescription` in Info.plist describing the use of Music. The additional product uses AppleScript on the sending Mac. Enable this only with the user's consent.

```swift
import SonyHTControl
#if os(macOS)
import SonyHTControlMusic

func withMusicFallback(address: String) throws -> SonyHTClient {
    try SonyHTClient(address: address, airPlaySender: MusicAirPlaySender())
}
#endif
```

The default client has no sender. If you package a command-line executable manually, copy the SwiftPM resource bundle for the optional product into the app's Resources directory. A custom sender can implement `AirPlaySender`.

## Live updates

```swift
import SonyHTControl

func observe(_ speaker: SonyHTClient) async throws {
    for try await state in speaker.updates(pollInterval: 5) {
        if let volume = state.volume { print(volume) }
    }
}
```

`updates()` emits an initial snapshot and then changed snapshots. It subscribes to the supported WebSocket events and also polls every five seconds by default. The interval is in seconds. This covers missed events and HTTP-only systems. If you already manage polling, use `for await event in speaker.notifications()` and call `read()` when appropriate. Events are `.volume`, `.power`, `.settings`, `.nowPlaying` and `.playbackActions`.

Cancel the observing task when the view closes to release sockets and timers. SwiftUI's `.task` handles this for the view lifetime. Keep the loop inside that task. A failed HTTP read ends the snapshot stream with an error. Restart it after the connection recovers.

## Errors and tests

Catch `SonyHTError` for invalid addresses, unavailable discovery, unrecognized devices, missing volume, HTTP status failures, malformed responses and rejected commands. A `.rejected(method:code:message:)` error includes Sony's details. Network and cancellation errors can also propagate. A missing optional service leaves its fields unavailable.

Run `swift test` at the repository root. Set `SONY_AUDIO_TEST_IP=192.0.2.10` with your speaker's address when you want to include the read-only hardware test.
