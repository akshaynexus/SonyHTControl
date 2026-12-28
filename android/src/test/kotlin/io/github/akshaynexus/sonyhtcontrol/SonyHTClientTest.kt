package io.github.akshaynexus.sonyhtcontrol

import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SonyHTClientTest {
    @Test fun addressAndSsdpValidation() {
        assertEquals("192.0.2.10:10000", SonyHTClient("192.0.2.10").address)
        for (invalid in listOf("300.1.1.1", "010.1.1.1", "host", "127.0.0.1:0", "127.0.0.1:65536", "http://127.0.0.1"))
            assertThrows(IllegalArgumentException::class.java) { SonyHTClient(invalid) }
        val target = "urn:schemas-sony-com:service:ScalarWebAPI:1"
        assertTrue(isSonyResponse("HTTP/1.1 200 OK\r\nst: $target\r\n\r\n"))
        assertFalse(isSonyResponse("HTTP/1.1 400 Bad\r\nST: $target\r\n\r\n"))
        assertFalse(isSonyResponse("HTTP/1.1 200 OK\r\n\r\nST: $target"))
    }

    private fun MockWebServer.client() = SonyHTClient("127.0.0.1:$port")

    private fun MockWebServer.replies(result: (String) -> String) {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val method = JSONObject(request.body.readUtf8()).getString("method")
                return MockResponse().setBody(result(method))
            }
        }
    }

    @Test fun identitySettingsAndPlayback() = runBlocking {
        MockWebServer().use { server ->
            server.replies { method ->
                val result = when (method) {
                    "getInterfaceInformation" -> """[{"serverName":"Den"}]"""
                    "getSystemInformation" -> """[{"wirelessMacAddr":"00:00:00:00:00:00","serialNumber":"S1"}]"""
                    "getPowerStatus" -> """[{"status":"active"}]"""
                    "getVolumeInformation" -> """[[{"volume":18,"maxVolume":60,"mute":"off"}]]"""
                    "getSoundSettings" -> """[[
                        {"target":"soundField","isAvailable":false,"candidate":[{"value":"cinemaStudio"}]},
                        {"target":"nightMode","currentValue":"on"},
                        {"target":"rearspeakerLevel","currentValue":"7"}
                    ]]"""
                    "getPlayingContentInfo" -> """[[{"title":"Track","durationSec":175.25,"positionMsec":0,"positionSec":10,"source":"cast","content":{"thumbnailUrl":"http://other.example/art"}}]]"""
                    "getAvailablePlaybackFunction" -> """[[{"functions":[{"function":"pause","isAvailable":true}]}]]"""
                    else -> "[]"
                }
                """{"result":$result}"""
            }
            val client = server.client()
            assertEquals(SonyHTDevice("ht-s1", "Den", client.address), client.identify())
            val state = client.read()
            assertEquals(18, state.volume)
            assertEquals(60, state.maxVolume)
            assertEquals(false, state.isMuted)
            assertEquals(true, state.nightMode)
            assertEquals(7, state.rearSpeakerLevel)
            assertTrue(state.isSoundModeLocked)
            assertEquals(listOf(SoundMode.CINEMA), state.soundModes)
            assertEquals("Track", state.playback?.title)
            assertEquals(175250L, state.playback?.durationMilliseconds)
            assertEquals(0L, state.playback?.positionMilliseconds)
            assertNull(state.playback?.thumbnail)
            assertEquals(setOf(PlaybackAction.PAUSE), state.playback?.actions)
        }
    }

    @Test fun standbyAndActiveRejections() = runBlocking {
        MockWebServer().use { server ->
            var status = "standby"
            server.replies { method ->
                if (method == "getPowerStatus") """{"result":[{"status":"$status"}]}"""
                else """{"error":[12,"Unavailable"]}"""
            }
            val client = server.client()
            assertNull(client.read().volume)
            assertEquals(3, server.requestCount)
            status = "active"
            try {
                client.read()
                fail("Expected an active speaker's volume error")
            } catch (error: SonyHTException) {
                assertEquals("getVolumeInformation", error.method)
                assertEquals(12, error.code)
            }
        }
    }

    @Test fun controlPayloadsAndLimits() = runBlocking {
        MockWebServer().use { server ->
            repeat(18) { server.enqueue(MockResponse().setBody("""{"result":[]}""")) }
            val client = server.client()
            client.setVolume(120)
            client.setPower(false)
            client.setMute(true)
            client.setSubwooferLevel(-1)
            client.setRearSpeakerLevel(20)
            client.setAvSyncMilliseconds(66)
            client.setSoundMode(SoundMode.CINEMA)
            client.setNightMode(false)
            client.setVoiceMode(true)
            client.setImmersiveAE(true)
            PlaybackAction.entries.forEach { client.playback(it) }
            client.seek(1600)
            fun params(method: String, service: String = "audio", version: String = "1.1"): JSONObject {
                val request = server.takeRequest()
                assertEquals("/sony/$service", request.path)
                val body = JSONObject(request.body.readUtf8())
                assertEquals(method, body.getString("method"))
                assertEquals(version, body.getString("version"))
                return body.getJSONArray("params").getJSONObject(0)
            }
            assertEquals("100", params("setAudioVolume").getString("volume"))
            assertEquals("standby", params("setPowerStatus", "system").getString("status"))
            assertEquals("on", params("setAudioMute").getString("mute"))
            for ((target, value) in listOf("subwooferLevel" to "0", "rearspeakerLevel" to "12", "avSyncMs" to "75",
                "soundField" to "cinemaStudio", "nightMode" to "off", "voice" to "on", "soundEnhancer" to "on")) {
                val setting = params("setSoundSettings").getJSONArray("settings").getJSONObject(0)
                assertEquals(target, setting.getString("target"))
                assertEquals(value, setting.getString("value"))
            }
            params("setPlayPreviousContent", "avContent", "1.0")
            params("setPlayNextContent", "avContent", "1.0")
            assertTrue(params("setPlayContent", "avContent", "1.2").getBoolean("resume"))
            params("pausePlayingContent", "avContent", "1.1")
            params("stopPlayingContent", "avContent", "1.1")
            assertEquals("fwd", params("scanPlayingContent", "avContent", "1.0").getString("direction"))
            assertEquals("bwd", params("scanPlayingContent", "avContent", "1.0").getString("direction"))
            assertEquals(1600L, params("setPlayContent", "avContent", "1.2").getLong("positionMsec"))
            assertThrows(IllegalArgumentException::class.java) { runBlocking { client.seek(-1) } }
            Unit
        }
    }

    @Test fun senderControlsOnlyTheAirPlayInput() = runBlocking {
        MockWebServer().use { server ->
            var source = "extInput:airPlay"
            server.replies { method ->
                if (method == "setPlayContent" && source == "extInput:airPlay")
                    return@replies """{"error":[3,"Illegal Argument"]}"""
                val result = when (method) {
                    "getInterfaceInformation" -> """[{"modelName":"HT-A9"}]"""
                    "getSystemInformation" -> """[{"serialNumber":"test"}]"""
                    "getVolumeInformation" -> """[[{"volume":14}]]"""
                    "getPlayingContentInfo" -> """[[{"source":"$source","positionSec":-1,"durationMsec":0}]]"""
                    else -> "[]"
                }
                """{"result":$result}"""
            }
            val sent = mutableListOf<String>()
            val sender = object : AirPlaySender {
                override suspend fun timing(device: SonyHTDevice) = PlaybackTiming(10000, 1500)
                override suspend fun play(device: SonyHTDevice): Boolean {
                    sent.add("play " + device.id)
                    return true
                }
                override suspend fun seek(device: SonyHTDevice, positionMilliseconds: Long): Boolean {
                    sent.add("seek $positionMilliseconds")
                    return true
                }
            }
            val client = SonyHTClient(server.client().address, sender)
            assertEquals(1500L, client.read().playback?.positionMilliseconds)
            client.playback(PlaybackAction.PLAY)
            client.seek(4000)
            source = "extInput:hdmi"
            assertNull(client.read().playback?.durationMilliseconds)
            client.playback(PlaybackAction.PLAY)
            client.seek(0)
            assertEquals(listOf("play ht-test", "seek 4000"), sent)
        }
    }

    // Hardware tests are read-only. Supply the address through the environment at test time.
    @Test fun liveSpeakerReadOnly() = runBlocking {
        val address = System.getenv("SONY_AUDIO_TEST_IP")
        org.junit.Assume.assumeTrue(!address.isNullOrBlank())
        val speaker = SonyHTClient(requireNotNull(address))
        val device = speaker.identify()
        assertTrue(device.name.isNotBlank())
        val state = speaker.read()
        assertTrue(state.volume != null || state.isPoweredOn == false)
        state.playback?.let { track ->
            println("Actions ${track.actions}, timing present: ${track.positionMilliseconds != null}")
        }
        Unit
    }

    @Test fun websocketRefreshesBeforePoll() = checkUpdates(push = true)
    @Test fun httpOnlyPolling() = checkUpdates(push = false)

    private fun checkUpdates(push: Boolean) = runBlocking {
        MockWebServer().use { server ->
            val level = AtomicInteger(18)
            val subscribed = CompletableDeferred<WebSocket>()
            val listener = object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    val message = JSONObject(text)
                    val entry = """{"name":"notifyVolumeInformation","version":"1.1"}"""
                    if (message.getInt("id") == 1) {
                        webSocket.send("""{"id":1,"result":[{"disabled":[$entry]}]}""")
                    } else {
                        val enabled = message.getJSONArray("params").getJSONObject(0).getJSONArray("enabled")
                        if (enabled.length() == 1 && enabled.getJSONObject(0).getString("version") == "1.1")
                            subscribed.complete(webSocket)
                    }
                }
            }
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    if (request.getHeader("Upgrade") != null)
                        return if (push && request.path == "/sony/audio") MockResponse().withWebSocketUpgrade(listener)
                        else MockResponse().setResponseCode(404)
                    val method = JSONObject(request.body.readUtf8()).getString("method")
                    val result = if (method == "getVolumeInformation") """[[{"volume":${level.get()}}]]""" else "[]"
                    return MockResponse().setBody("""{"result":$result}""")
                }
            }
            val states = withTimeout(5000) {
                server.client().updates(if (push) 60000 else 100).onEach {
                    if (level.getAndSet(26) == 18 && push)
                        subscribed.await().send("""{"method":"notifyVolumeInformation"}""".encodeUtf8())
                }.take(2).toList()
            }
            assertEquals(listOf(18, 26), states.map { it.volume })
        }
    }
}
