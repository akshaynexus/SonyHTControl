# SonyHTControl

Control compatible Sony home theater systems on your local network through Sony's Audio Control API. The clients talk directly to the speaker over HTTP and WebSockets. No TV, ADB, cloud service or account is involved in speaker control.

## Swift

Add `https://github.com/akshaynexus/SonyHTControl.git` in Xcode, select version `0.3.0` and choose **SonyHTControl**. See the [Swift guide](swift/README.md) for SwiftPM setup, local network permissions, available commands, live updates and error handling.

```swift
import SonyHTControl

func showVolume() async throws {
    let speaker = try SonyHTClient(address: "192.0.2.10")
    let state = try await speaker.read()
    if let volume = state.volume { print(volume) }
}
```

## Node.js

Install the same Git tag with npm. The package is ESM, includes TypeScript declarations and has no runtime dependencies. The [Node.js guide](node/README.md) covers discovery, control methods, live updates, cancellation and use of the portable JavaScript module.

```sh
npm install git+https://github.com/akshaynexus/SonyHTControl.git#0.3.0
```

```js
import {SonyHTClient} from 'sony-ht-control';

const speaker = new SonyHTClient('192.0.2.10');
const state = await speaker.read();
console.log(state.volume, state.playback?.title);
```

## Android with Kotlin

The [Android guide](android/README.md) covers Gradle installation, Android network permissions, suspend functions and live updates with Flow. The Android library targets API 23 and newer. Add the `android/` build to an app or consume its AAR through a local Maven repository.

```kotlin
import io.github.akshaynexus.sonyhtcontrol.SonyHTClient

suspend fun showVolume() {
    val speaker = SonyHTClient("192.0.2.10")
    println(speaker.read().volume)
}
```

## Compatibility

Replace the example addresses with your speaker's IPv4 address. Use a trusted LAN. The speaker's local API uses unencrypted HTTP, normally on port 10000. Enable network control and, if needed, network standby in its settings. Discovery works only on networks that pass the relevant multicast traffic. A manual address also works across routed networks when the speaker is reachable.

The HT-A9 is the reference model. Other devices exposing the same services may support a subset of features. Check the current input's reported settings and playback actions. Some inputs lock sound modes, and some speakers only support periodic refresh.

## Playback support

All three clients use Sony's `avContent` API first. They report track metadata, playback state, available actions and optional position and duration in milliseconds. A missing time stays unknown. Read the current input's capabilities before sending a command.

We tested the HT-A9 with Music sending AirPlay from macOS. The speaker paused and changed tracks directly. It withheld timing, rejected resume and absolute seek with Sony error 3, and accepted scan commands without a confirmed jump. The advertised actions can overstate what works on the current input. [Playback notes](PLAYBACK.md) describe the wire requests, measured behavior and optional sender adapters.

## Development

SwiftPM and npm both install from the repository root. Android has its own Gradle wrapper.

| Client | Sources and guide | Test command from the repository root |
| --- | --- | --- |
| Swift | [swift/](swift/) | `swift test` on macOS |
| Node.js | [node/](node/) | `npm test` with Node.js 22.4 or later |
| Android | [android/](android/) | `./android/gradlew -p android testDebugUnitTest` |

Tests use simulated speakers. Set `SONY_AUDIO_TEST_IP` to opt into read-only Swift and Kotlin tests on real hardware.

## License

SonyHTControl is available under the [MIT License](LICENSE). Third-party components, including the Gradle wrapper, retain their respective licenses.
