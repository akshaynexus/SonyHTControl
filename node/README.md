# SonyHTControl for Node.js

Use Node.js 22.4 or later. The package uses native fetch, WebSocket and UDP support. It ships as ES modules with [TypeScript declarations](index.d.ts).

```sh
npm install git+https://github.com/akshaynexus/SonyHTControl.git#0.3.0
```

From a local checkout you can use `npm install ../SonyHTControl`. Both commands point to the repository root. No npm registry release is required.

## Read a speaker

Save this example as `status.mjs`, replace the address, and run `node status.mjs`.

```js
import {SonyHTClient} from 'sony-ht-control';

const speaker = new SonyHTClient('192.0.2.10', {timeoutMs: 3500});
const device = await speaker.identify();
const state = await speaker.read();
console.log(device.displayName, device.model, device.target);
console.log(state.powerState, state.volume, state.muted);
console.log(state.playback?.title ?? state.source ?? 'Idle');
```

Addresses are IPv4 with an optional port, for example `192.0.2.10:10000`. The default request timeout is 3500 ms. Use a trusted network. The speaker's local control API is unencrypted.

`identify()` returns an identity including `htId`, `ip`, `port`, `target`, `displayName`, `model`, `mac`, `serialNumber` and `firmware`. Use `htId` to match saved rooms when an address changes. Its fallback uses the model and IP if the device supplies no hardware address or serial.

## Discover speakers

```js
import {SonyHTClient} from 'sony-ht-control';

const devices = await SonyHTClient.discover({timeoutMs: 5000});
for (const device of devices) {
    console.log(device.displayName, device.target);
}
```

Discovery sends one SSDP search for Sony's ScalarWebAPI service and verifies each sender on port 10000 with the Audio Control API. The promise returns an array of distinct identities at the deadline, five seconds by default. An empty list is valid. Try a manual address if multicast is blocked, the speaker is asleep, or it listens on a different port.

## Read and change settings

`read()` returns a snapshot. Optional fields are `null` when unavailable. Use `read({includePlayback: false})` for just the audio and power calls. The `availableTargets` array lists the exposed Sony sound setting names.

| Snapshot fields | Method | Accepted values |
| --- | --- | --- |
| `powerState` | `setPower(true)` | Boolean. State is `awake`, `standby` or `null`. |
| `volume`, `minVolume`, `maxVolume` | `setVolume(18)`, `adjustVolume(-2)` | Absolute 0–100 or signed delta. Respect device limits. |
| `muted` | `setMute(false)` | Boolean |
| `subwoofer`, `rear` | `setSubwooferLevel(6)`, `setRearLevel(5)` | 0–12 |
| `avSyncMs` | `setAvSync(50)` | 0–300 ms, rounded to 25 ms |
| `immersiveAe`, `nightMode`, `voiceMode` | `setImmersiveAe(true)`, `setNightMode(false)`, `setVoiceMode(true)` | Boolean |
| `soundMode`, `soundModes`, `isSoundModeLocked` | `setSoundMode('cinema')` | `auto`, `cinema`, `music`, `standard` |
| `source`, `playback` | `playback('pause')` | `previous`, `play`, `pause`, `next`, `stop`, `scanForward`, `scanBackward` |

Await each command. Absolute values are clamped to the ranges above. Playback can include a title, artist, album, state, speaker-hosted thumbnail URL and supported actions. Check availability before sending a command.

```js
async function selectCinema(speaker) {
    const state = await speaker.read();
    if (!state.isSoundModeLocked && state.soundModes.includes('cinema'))
        await speaker.setSoundMode('cinema');
}

async function pauseIfSupported(speaker) {
    const {playback} = await speaker.read();
    if (playback?.actions.includes('pause'))
        await speaker.playback('pause');
}
```

## Track timing and seeking

```js
async function seekToThirtySeconds(speaker) {
    const {playback} = await speaker.read();
    if (playback?.positionMs != null && playback.durationMs > 30_000) {
        console.log(playback.positionMs, playback.durationMs);
        await speaker.seek(30_000);
    }
}
```

Timing fields are in milliseconds or `null` when unavailable. The speaker may reject a seek for the current input. Portable clients can call `protocol.seek(ip, port, positionMs)`.

### Optional Music fallback on macOS

```js
import {SonyHTClient} from 'sony-ht-control';
import {MusicAirPlaySender} from 'sony-ht-control/music';

const speaker = new SonyHTClient('192.0.2.10', {airPlaySender: new MusicAirPlaySender()});
```

The separate `/music` module uses AppleScript on the Mac running Music and requires Automation access. The default client uses Sony alone. See [playback notes](../PLAYBACK.md) for precise fallback conditions and HT-A9 test results.

## Live updates and cancellation

```js
import {SonyHTClient} from 'sony-ht-control';

const speaker = new SonyHTClient('192.0.2.10');
const controller = new AbortController();
process.once('SIGINT', () => controller.abort());
try {
    for await (const state of speaker.updates({signal: controller.signal, pollIntervalMs: 5000})) {
        console.log(state.volume, state.playback?.title);
    }
} catch (error) {
    if (error.name !== 'AbortError') throw error;
}
```

The iterator emits an initial snapshot and then changed snapshots. It listens to advertised audio, system and playback notifications and also polls every five seconds by default (minimum 100 ms). A speaker without WebSocket support still works over HTTP. Break out of the loop to release resources or abort the signal to interrupt a pending wait.

Supply `{signal}` to discovery, identification and reads or as the final argument to any command. Network, timeout and cancellation errors propagate. A failed read ends the iterator. Catch `SonyHTError` from the package to inspect a Sony rejection's `method` and `code`. Standby may have no volume. Missing optional services leave the corresponding fields unavailable.

## Portable JavaScript module

The `sony-ht-control/core` export is a single file, `node/core.js`. It contains the same method builders and parsers used by the Node client. A runtime such as GJS can load this file by relative path and supply its own HTTP adapter. The adapter receives a URL, a JSON-serializable request object and the options for that call. Return the decoded JSON envelope and throw for transport or HTTP errors.

```js
import {SonyHTProtocol} from 'sony-ht-control/core';

const protocol = new SonyHTProtocol(async (url, payload, {signal}) => {
    const response = await fetch(url, {
        method: 'POST',
        headers: {'content-type': 'application/json'},
        body: JSON.stringify(payload),
        redirect: 'error',
        signal,
    });
    if (!response.ok) throw new Error('HTTP ' + response.status);
    return response.json();
});
const device = await protocol.inspectDevice('192.0.2.10', 10000);
const state = await protocol.fetchState(device.ip, device.port);
console.log(device.displayName, state.volume);
```

The portable methods take IP and port before the command arguments, for example `await protocol.setMute(device.ip, device.port, false)`. Playback metadata is opt-in via `fetchState(ip, port, {includePlayback: true})`. The host handles networking, discovery and refresh scheduling.

Run `npm test` from the repository root. The tests use loopback HTTP and simulated discovery and WebSocket transports.
