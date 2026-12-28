# Playback behavior

The Swift, Node.js and Kotlin clients use the speaker's local Sony Audio Control API. Results vary with model, firmware, input and the app sending audio. The following observations are from an HT-A9 playing AirPlay from Music on a Mac.

| Operation | Sony avContent request | Observation on that session |
| --- | --- | --- |
| Now playing | `getPlayingContentInfo` 1.2 | Reported title, artist, album, artwork, input and state. Track metadata could stay stale while paused. |
| Timing | `positionMsec`, `durationMsec` or fractional `positionSec`, `durationSec` | The HT-A9 advertised the fields in the method signature but omitted them in AirPlay responses. |
| Available controls | `getAvailablePlaybackFunction` 1.0 | Advertised play, pause, stop, next, previous and both scan directions. |
| Pause | `pausePlayingContent` 1.1 | Paused the sender and speaker. Sending pause again did not resume. |
| Skip tracks | `setPlayNextContent` / `setPlayPreviousContent` 1.0 | Next changed the sender's track. Previous returned to the original. |
| Resume | `setPlayContent` 1.2 with `resume: true` | Rejected with code 3 (Illegal Argument), including attempts with the current AirPlay URI. |
| Absolute seek | `setPlayContent` 1.2 with `positionMsec` | Rejected with code 3. Seconds and current URI variants also failed. |
| Scan | `scanPlayingContent` 1.0 with `direction` set to `fwd` or `bwd` | Both returned success without a verified time jump. |
| Stop | `stopPlayingContent` 1.1 | Advertised. Tested against mock receivers only to preserve the live AirPlay session. |

The library returns whole milliseconds, preferring valid millisecond fields over seconds. Position zero is valid. Unknown positions, negative values and zero duration remain unavailable. Absolute seeks take 0 through 2,147,483,647 ms. Check the current track length before seeking. Treat a successful command response as an acknowledgement and refresh the state to check its effect. The default client never controls another application.

## Optional AirPlay support

A caller can supply an AirPlay sender. The client consults it only on `extInput:airPlay`, to fill missing times or handle an explicit Sony code 3 rejection of resume or seek. A timeout, another Sony error or a successful API response never triggers a second control command. If the sender does not match, the original rejection is returned. The caller can still use direct Sony pause, previous and next.

For [Swift on macOS](swift/README.md#optional-music-fallback-on-macos) and [Node.js on macOS](node/README.md#optional-music-fallback-on-macos), the separate Music adapter uses AppleScript to read player position and duration, play or seek. It checks that Music is running and its only selected output is active and matches the speaker's hardware address. It never launches Music or changes the output. macOS may ask for Automation permission. We verified timing, resume and short seeks through this adapter. These are sender-side capabilities.

The [Android library](android/README.md#track-timing-and-seeking) accepts an optional app-provided sender. No Mac automation is bundled with Android. Other AirPlay senders, including a phone playing to the speaker, need their own supported integration.
