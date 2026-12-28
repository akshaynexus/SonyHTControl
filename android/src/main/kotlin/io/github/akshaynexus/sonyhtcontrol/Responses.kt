package io.github.akshaynexus.sonyhtcontrol

import kotlin.math.roundToLong
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONObject

internal fun JSONArray?.objects(): List<JSONObject> =
    if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }

internal fun JSONObject?.text(key: String): String? =
    (this?.opt(key) as? String)?.trim()?.takeIf { it.isNotEmpty() }

internal fun JSONArray?.outputs() = this?.optJSONArray(0).objects()

internal fun syncStep(ms: Int) = (ms.coerceIn(0, 300) + 12) / 25 * 25

private fun flag(value: String?): Boolean? = when (value) {
    "on" -> true
    "off" -> false
    else -> null
}

internal fun parseState(
    power: Boolean?,
    volume: JSONArray?,
    settings: JSONArray?,
    content: JSONObject?,
    functions: JSONArray?,
    host: String,
): SonyHTState {
    val output = volume.outputs().firstOrNull { it.opt("volume") is Number }
    val level = (output?.opt("volume") as? Number)?.toInt()?.coerceIn(0, 100)
    if (level == null && power != false)
        throw SonyHTException("getVolumeInformation", "Missing volume")

    val fields = settings.outputs().associateBy { it.text("target") }
    fun value(target: String) = fields[target]?.takeIf { it.optBoolean("isAvailable", true) }
        ?.opt("currentValue")?.toString()?.trim()
    val field = fields["soundField"]
    val candidates = field?.optJSONArray("candidate").objects()
    val modes = SoundMode.entries.filter { mode ->
        field != null && (candidates.isEmpty() || candidates.any {
            it.text("value") == mode.wire && it.optBoolean("isAvailable", true)
        })
    }
    return SonyHTState(
        isPoweredOn = power,
        volume = level,
        maxVolume = output?.optInt("maxVolume", 100)?.takeIf { it in 1..100 } ?: 100,
        isMuted = flag(output.text("mute")),
        subwooferLevel = value("subwooferLevel")?.toIntOrNull()?.coerceIn(0, 12),
        rearSpeakerLevel = value("rearspeakerLevel")?.toIntOrNull()?.coerceIn(0, 12),
        avSyncMilliseconds = value("avSyncMs")?.toIntOrNull()?.let(::syncStep),
        immersiveAE = flag(value("soundEnhancer")),
        nightMode = flag(value("nightMode")),
        voiceMode = flag(value("voice")),
        soundMode = SoundMode.entries.find { it.wire == value("soundField") },
        soundModes = modes,
        isSoundModeLocked = field?.optBoolean("isAvailable", true) == false,
        source = content.text("source"),
        playback = content?.let { parsePlayback(it, functions, host) },
    )
}

private fun JSONObject.milliseconds(field: String, minimum: Double): Long? {
    val ms = (opt(field + "Msec") as? Number)?.toDouble()
    val seconds = (opt(field + "Sec") as? Number)?.toDouble()
    val range = minimum..Int.MAX_VALUE.toDouble()
    return when {
        ms != null && ms in range -> ms.roundToLong()
        seconds != null && seconds * 1000 in range -> (seconds * 1000).roundToLong()
        else -> null
    }
}

private fun parsePlayback(item: JSONObject, functions: JSONArray?, host: String): Playback {
    val supported = functions.outputs().firstOrNull()?.optJSONArray("functions").objects()
        .filter { it.optBoolean("isAvailable") }.map { it.text("function") }
    val artwork = item.optJSONObject("content").text("thumbnailUrl")?.toHttpUrlOrNull()
        ?.takeIf { it.host == host && it.username.isEmpty() && it.password.isEmpty() }
    return Playback(
        title = item.text("title") ?: item.text("programTitle"),
        artist = item.text("artist"),
        album = item.text("albumName"),
        thumbnail = artwork?.toString(),
        state = item.optJSONObject("stateInfo").text("state"),
        durationMilliseconds = item.milliseconds("duration", 1.0),
        positionMilliseconds = item.milliseconds("position", 0.0),
        actions = PlaybackAction.entries.filterTo(mutableSetOf()) { it.wire in supported },
    )
}
