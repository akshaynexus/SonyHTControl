# SonyHTControl for Android

This is a Kotlin Android library (AAR) for Android 6.0 / API 23 or newer. It uses OkHttp, suspend functions and Kotlin Flow. You can call the client from a coroutine on the main thread. No Activity, service or background worker is required.

## Add to an Android app

From your projects directory, check out the library next to the app. Use JDK 17 and install Android SDK Platform 36 to build the library.

```sh
git clone --branch 0.3.0 https://github.com/akshaynexus/SonyHTControl.git
```

**From source** with a compatible Gradle build, add this line to the app's `settings.gradle.kts`. The library uses the [Android Gradle plugin 9.5](https://developer.android.com/build/releases/agp-9-5-0-release-notes) and includes its own wrapper for standalone builds.

```kotlin
includeBuild("../SonyHTControl/android")
```

**From local Maven** if you want to build the library independently, run the following in the checkout. Use this option instead of the `includeBuild` line when the app uses an older Gradle version.

```sh
cd SonyHTControl/android
./gradlew publishToMavenLocal
```

For this option, include `mavenLocal()` in the app's dependency repositories, alongside `google()` and `mavenCentral()`. The versioned artifact includes dependency metadata. The coordinate below resolves through the included build or local Maven.

**For either option**, add the dependency to your app module's `build.gradle.kts`.

```kotlin
dependencies {
    implementation("io.github.akshaynexus:sony-ht-control:0.3.0")
}
```

## Networking

The AAR declares `android.permission.INTERNET`. If your app targets API 37 or higher, declare `android.permission.ACCESS_LOCAL_NETWORK` in your app manifest and request it at runtime on Android 17 or later before starting discovery or connecting. See [Android local network permission](https://developer.android.com/privacy-and-security/local-network-permission) for the target SDK rules and permission flow.

Sony's local API uses HTTP and unencrypted WebSockets. Only use it on a trusted LAN. Your app controls cleartext access. For a known speaker, set `android:networkSecurityConfig="@xml/network_security_config"` on the application element and merge a rule for that address into `res/xml/network_security_config.xml`. Replace the example address with the actual speaker address.

```xml
<network-security-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain>192.0.2.10</domain>
    </domain-config>
</network-security-config>
```

A rule for one address only covers that host. Account for DHCP changes or use a reserved address. Discovery also needs to verify responding addresses over HTTP. Review [Android Network Security Configuration](https://developer.android.com/privacy-and-security/security-config) for your application's policy.

## Identify and read a speaker

Pass an IPv4 address or an address with a custom port, for example `192.0.2.10:10000`. The default port is 10000. Use the following imports for these examples.

```kotlin
import io.github.akshaynexus.sonyhtcontrol.PlaybackAction
import io.github.akshaynexus.sonyhtcontrol.SonyHTClient
import io.github.akshaynexus.sonyhtcontrol.SoundMode

suspend fun inspect(address: String) {
    val speaker = SonyHTClient(address)
    val device = speaker.identify()
    val state = speaker.read()
    println("${device.name} is at ${device.address}")
    println(state.playback?.title ?: state.source ?: "Idle")
    state.volume?.let { println("Volume $it of ${state.maxVolume}") }
}
```

Keep `device.id` if you persist rooms. The client uses a hardware address or serial when available and falls back to the address. Unavailable settings are null. A speaker in standby may report power with no volume.

## Discovery

```kotlin
suspend fun discover() {
    for (device in SonyHTClient.discover(timeoutMs = 5000)) {
        println("${device.name} at ${device.address}")
    }
}
```

Discovery sends an SSDP search for Sony's ScalarWebAPI service and checks each sender on port 10000. It returns one entry per verified identity after five seconds by default. Try a manual address if multicast is blocked or the speaker uses a different port.

## Commands

Check the current input's capabilities first. Numeric values are clamped to the ranges below.

```kotlin
suspend fun selectCinema(speaker: SonyHTClient) {
    val state = speaker.read()
    if (!state.isSoundModeLocked && SoundMode.CINEMA in state.soundModes) {
        speaker.setSoundMode(SoundMode.CINEMA)
    }
}

suspend fun pauseIfSupported(speaker: SonyHTClient) {
    if (speaker.read().playback?.actions?.contains(PlaybackAction.PAUSE) == true) {
        speaker.playback(PlaybackAction.PAUSE)
    }
}
```

| State property | Example call on `SonyHTClient` | Values |
| --- | --- | --- |
| `isPoweredOn`, `isMuted` | `setPower(true)`, `setMute(false)` | Boolean |
| `volume`, `maxVolume` | `setVolume(18)` | 0–100. Respect a lower reported maximum. |
| `subwooferLevel`, `rearSpeakerLevel` | `setSubwooferLevel(5)`, `setRearSpeakerLevel(6)` | 0–12 |
| `avSyncMilliseconds` | `setAvSyncMilliseconds(50)` | 0–300 ms, rounded to 25 ms |
| `immersiveAE`, `nightMode`, `voiceMode` | `setImmersiveAE(true)`, `setNightMode(false)`, `setVoiceMode(true)` | Boolean |
| `soundMode`, `soundModes`, `isSoundModeLocked` | `setSoundMode(SoundMode.CINEMA)` | AUTO, CINEMA, MUSIC, STANDARD |
| `source`, `playback` | `playback(PlaybackAction.PAUSE)` | PREVIOUS, NEXT, PLAY, PAUSE, STOP, SCAN_FORWARD, SCAN_BACKWARD |

Playback can include a title, artist, album, state, speaker-hosted thumbnail URL and available actions.

## Track timing and seeking

```kotlin
suspend fun seekToThirtySeconds(speaker: SonyHTClient) {
    val track = speaker.read().playback ?: return
    val position = track.positionMilliseconds ?: return
    val duration = track.durationMilliseconds ?: return
    println("$position of $duration ms")
    if (duration > 30_000L) speaker.seek(30_000L)
}
```

Times are nullable millisecond values. Seeking can fail even when the source reports a position. On Android, the default client uses Sony's API alone. It cannot automate Music on another device. If your app already controls the AirPlay sender, you can implement `AirPlaySender` and pass it as `SonyHTClient(address, airPlaySender = sender)`. Check that the supplied device is the active destination before handling any request. See [playback notes](../PLAYBACK.md) for the fallback rules.

## Live state and errors

```kotlin
suspend fun observe(speaker: SonyHTClient) {
    speaker.updates(pollIntervalMs = 5000).collect { state ->
        println(state.volume)
    }
}
```

`updates()` is a cold Flow. It emits an initial snapshot, then changed snapshots, refreshing on advertised WebSocket events and polling every five seconds by default (minimum 100 ms). Use `notifications()` when you only need the event types. Each collection opens separate subscriptions. Share one collection in a view model for multiple views. Collect in a lifecycle-aware scope and cancel when the UI stops observing to close connections.

A failed read ends the Flow. Catch `SonyHTException` for Sony errors (inspect `method` and optional `code`), or `IOException` for general communication failures. Retry after connectivity recovers. Invalid addresses throw `IllegalArgumentException`. Allow coroutine cancellation to propagate.

## Build and test

From the `android/` directory run `./gradlew testDebugUnitTest lintRelease assembleRelease`. Tests use a loopback speaker. To include a read-only check of a real system, set `SONY_AUDIO_TEST_IP` and run `./gradlew testDebugUnitTest --rerun-tasks`. The AAR is written to `build/outputs/aar/`. Use `./gradlew publishReleasePublicationToBuildRepository` for a local Maven repository at `build/repo/` containing the AAR, sources and dependency metadata.
