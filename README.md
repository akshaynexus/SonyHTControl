# SonyHTControl

Control compatible Sony home theater systems on your local network through Sony's Audio Control API. The clients talk directly to the speaker over HTTP and WebSockets. No TV, ADB, cloud service or account is involved in speaker control.

## Swift

Add `https://github.com/akshaynexus/SonyHTControl.git` in Xcode and choose **SonyHTControl**. See the [Swift guide](swift/README.md) for SwiftPM setup, local network permissions, available commands, live updates and error handling.

```swift
import SonyHTControl

func showVolume() async throws {
    let speaker = try SonyHTClient(address: "192.0.2.10")
    let state = try await speaker.read()
    if let volume = state.volume { print(volume) }
}
```

## Compatibility

Replace the example addresses with your speaker's IPv4 address. Use a trusted LAN. The speaker's local API uses unencrypted HTTP, normally on port 10000. Enable network control and, if needed, network standby in its settings. Discovery works only on networks that pass the relevant multicast traffic. A manual address also works across routed networks when the speaker is reachable.

The HT-A9 is the reference model. Other devices exposing the same services may support a subset of features. Check the current input's reported settings and playback actions. Some inputs lock sound modes, and some speakers only support periodic refresh.

## Development

Run `swift test` from the repository root on macOS. The tests use a simulated speaker. Set `SONY_AUDIO_TEST_IP` to opt into a read-only test on real hardware.
