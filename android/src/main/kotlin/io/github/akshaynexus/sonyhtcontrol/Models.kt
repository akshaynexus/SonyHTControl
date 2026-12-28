package io.github.akshaynexus.sonyhtcontrol

import java.io.IOException

/** Use the ID to recognize an advertised speaker after a DHCP change. */
data class SonyHTDevice(val id: String, val name: String, val address: String)

enum class SoundMode(internal val wire: String) {
    AUTO("auto"), CINEMA("cinemaStudio"), MUSIC("music"), STANDARD("standard")
}

enum class PlaybackAction(internal val wire: String) {
    PREVIOUS("prev"), NEXT("next"), PLAY("playback"), PAUSE("pause")
}

data class Playback(
    val title: String?,
    val artist: String?,
    val album: String?,
    val thumbnail: String?,
    val state: String?,
    val actions: Set<PlaybackAction>,
)

/** Null indicates a setting the current input or speaker did not report. */
data class SonyHTState(
    val isPoweredOn: Boolean?,
    val volume: Int?,
    val maxVolume: Int,
    val isMuted: Boolean?,
    val subwooferLevel: Int?,
    val rearSpeakerLevel: Int?,
    val avSyncMilliseconds: Int?,
    val immersiveAE: Boolean?,
    val nightMode: Boolean?,
    val voiceMode: Boolean?,
    val soundMode: SoundMode?,
    val soundModes: List<SoundMode>,
    val isSoundModeLocked: Boolean,
    val source: String?,
    val playback: Playback?,
)

enum class SonyHTNotification(internal val service: String, internal val wire: String) {
    VOLUME("audio", "notifyVolumeInformation"),
    POWER("system", "notifyPowerStatus"),
    SETTINGS("system", "notifySettingsUpdate"),
    NOW_PLAYING("avContent", "notifyPlayingContentInfo"),
    PLAYBACK_ACTIONS("avContent", "notifyAvailablePlaybackFunction")
}

class SonyHTException(
    val method: String,
    message: String,
    val code: Int? = null,
    cause: Throwable? = null,
) : IOException("$method: $message", cause)
