package io.github.akshaynexus.sonyhtcontrol

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** One speaker on a trusted network. Requests are asynchronous and cancellable. */
class SonyHTClient @JvmOverloads constructor(address: String, private val airPlaySender: AirPlaySender? = null) {
    private val host = address.trim().substringBefore(':')
    val address: String

    init {
        val parts = host.split('.')
        require(parts.size == 4 && parts.all {
            val n = it.toIntOrNull()
            n != null && n in 0..255 && it == n.toString()
        }) { "Expected an IPv4 address" }
        val port = address.trim().substringAfter(':', "10000")
        require(port.matches(Regex("[0-9]{1,5}")) && port.toInt() in 1..65535) { "Invalid port" }
        this.address = "$host:${port.toInt()}"
    }

    companion object {
        private val http = OkHttpClient.Builder()
            .callTimeout(3500, TimeUnit.MILLISECONDS)
            .followRedirects(false)
            .retryOnConnectionFailure(false)
            .build()

        /** Search for Sony SSDP announcements and verify the responding devices. */
        suspend fun discover(timeoutMs: Long = 5000): List<SonyHTDevice> = discoverSpeakers(timeoutMs)
    }

    suspend fun identify(): SonyHTDevice = coroutineScope {
        val details = async { optional("getSystemInformation", "system", "1.4")?.optJSONObject(0) }
        val info = call("getInterfaceInformation", "system", "1.0").optJSONObject(0)
        val system = details.await()
        val name = info.text("serverName") ?: info.text("modelName") ?: system.text("model")
            ?: info.text("productName") ?: throw SonyHTException("getInterfaceInformation", "Unrecognized device")
        val id = listOf("wirelessMacAddr", "macAddr", "serialNumber")
            .firstNotNullOfOrNull { system.text(it)?.takeUnless { v -> v == "00:00:00:00:00:00" } }
        SonyHTDevice("ht-" + (id ?: address).lowercase(), name, address)
    }

    suspend fun read(): SonyHTState = coroutineScope {
        val settings = async { optional("getSoundSettings", params = JSONObject()) }
        val volume = async {
            try {
                Result.success(call("getVolumeInformation", params = JSONObject()))
            } catch (error: IOException) {
                Result.failure(error)
            }
        }
        val power = when (optional("getPowerStatus", "system")?.optJSONObject(0).text("status")) {
            "active" -> true
            "standby", "off" -> false
            else -> null
        }
        // A sleeping speaker can legitimately refuse the volume call.
        val levels = if (power == false) volume.await().getOrNull() else volume.await().getOrThrow()
        val info = async {
            if (power != false) optional("getPlayingContentInfo", "avContent", "1.2", JSONObject()) else null
        }
        val functions = if (power != false)
            optional("getAvailablePlaybackFunction", "avContent", "1.0", JSONObject()) else null
        val state = parseState(power, levels, settings.await(), info.await().outputs().firstOrNull(), functions, host)
        val playback = state.playback
        if (airPlaySender != null && state.source == "extInput:airPlay" && playback != null &&
            (playback.durationMilliseconds == null || playback.positionMilliseconds == null)) {
            val timing = try { airPlaySender.timing(identify()) } catch (_: IOException) { null }
            if (timing != null) return@coroutineScope state.copy(playback = playback.copy(
                durationMilliseconds = playback.durationMilliseconds ?: timing.durationMilliseconds,
                positionMilliseconds = playback.positionMilliseconds ?: timing.positionMilliseconds,
            ))
        }
        state
    }

    /** Only event types advertised by this speaker. Each collector opens its own subscriptions. */
    fun notifications(): Flow<SonyHTNotification> = events(http, address)

    /** Emit the initial state and changed snapshots, with polling even for HTTP-only devices. */
    fun updates(pollIntervalMs: Long = 5000): Flow<SonyHTState> = snapshots(pollIntervalMs)

    suspend fun setPower(on: Boolean) {
        call("setPowerStatus", "system", params = JSONObject().put("status", if (on) "active" else "standby"))
    }

    suspend fun setVolume(level: Int) {
        call("setAudioVolume", params = JSONObject().put("output", "").put("volume", level.coerceIn(0, 100).toString()))
    }

    suspend fun setMute(muted: Boolean) {
        call("setAudioMute", params = JSONObject().put("output", "").put("mute", flag(muted)))
    }

    suspend fun setSubwooferLevel(level: Int) = setting("subwooferLevel", level.coerceIn(0, 12).toString())
    suspend fun setRearSpeakerLevel(level: Int) = setting("rearspeakerLevel", level.coerceIn(0, 12).toString())
    suspend fun setAvSyncMilliseconds(ms: Int) = setting("avSyncMs", syncStep(ms).toString())
    suspend fun setImmersiveAE(on: Boolean) = setting("soundEnhancer", flag(on))
    suspend fun setNightMode(on: Boolean) = setting("nightMode", flag(on))
    suspend fun setVoiceMode(on: Boolean) = setting("voice", flag(on))
    suspend fun setSoundMode(mode: SoundMode) = setting("soundField", mode.wire)

    private suspend fun airPlayDevice(): SonyHTDevice? {
        val item = call("getPlayingContentInfo", "avContent", "1.2", JSONObject()).outputs().firstOrNull()
        return if (item.text("source") == "extInput:airPlay") identify() else null
    }

    /** Absolute position. The receiver can reject seeking for a given source. */
    suspend fun seek(positionMilliseconds: Long) {
        require(positionMilliseconds in 0..Int.MAX_VALUE.toLong()) { "Invalid position" }
        setPlayContent(positionMilliseconds)
    }

    private suspend fun setPlayContent(position: Long?) {
        val params = if (position != null) JSONObject().put("positionMsec", position) else JSONObject().put("resume", true)
        try {
            call("setPlayContent", "avContent", "1.2", params)
        } catch (error: SonyHTException) {
            if (error.code != 3 || airPlaySender == null) throw error
            val device = airPlayDevice() ?: throw error
            val handled = if (position == null) airPlaySender.play(device) else airPlaySender.seek(device, position)
            if (!handled) throw error
        }
    }

    suspend fun playback(action: PlaybackAction) {
        when (action) {
            PlaybackAction.PREVIOUS -> call("setPlayPreviousContent", "avContent", "1.0", JSONObject())
            PlaybackAction.NEXT -> call("setPlayNextContent", "avContent", "1.0", JSONObject())
            PlaybackAction.PAUSE -> call("pausePlayingContent", "avContent", "1.1", JSONObject())
            PlaybackAction.PLAY -> setPlayContent(null)
            PlaybackAction.STOP -> call("stopPlayingContent", "avContent", "1.1", JSONObject())
            PlaybackAction.SCAN_FORWARD, PlaybackAction.SCAN_BACKWARD -> {
                val direction = if (action == PlaybackAction.SCAN_FORWARD) "fwd" else "bwd"
                call("scanPlayingContent", "avContent", "1.0", JSONObject().put("direction", direction))
            }
        }
    }

    private fun flag(on: Boolean) = if (on) "on" else "off"

    private suspend fun setting(target: String, value: String) {
        val entry = JSONObject().put("target", target).put("value", value)
        call("setSoundSettings", params = JSONObject().put("settings", JSONArray().put(entry)))
    }

    private suspend fun optional(
        method: String, service: String = "audio", version: String = "1.1", params: JSONObject? = null,
    ): JSONArray? = try {
        call(method, service, version, params)
    } catch (_: IOException) {
        null
    }

    private suspend fun call(
        method: String, service: String = "audio", version: String = "1.1", params: JSONObject? = null,
    ): JSONArray = suspendCancellableCoroutine { continuation ->
        val payload = JSONObject().put("method", method).put("version", version).put("id", 1)
            .put("params", JSONArray().apply { if (params != null) put(params) })
        val request = Request.Builder().url("http://$address/sony/$service")
            .post(payload.toString().toRequestBody("application/json".toMediaType())).build()
        val call = http.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

            override fun onResponse(call: Call, response: Response) {
                val result = try {
                    response.use {
                        if (!it.isSuccessful) throw SonyHTException(method, "HTTP ${it.code}")
                        val body = JSONObject(it.body?.string().orEmpty())
                        body.optJSONArray("error")?.let { error ->
                            throw SonyHTException(method, error.optString(1, "Rejected"), (error.opt(0) as? Number)?.toInt())
                        }
                        body.getJSONArray("result")
                    }
                } catch (error: IOException) {
                    return continuation.resumeWithException(error)
                } catch (error: JSONException) {
                    return continuation.resumeWithException(SonyHTException(method, "Invalid response", cause = error))
                }
                continuation.resume(result)
            }
        })
    }
}
