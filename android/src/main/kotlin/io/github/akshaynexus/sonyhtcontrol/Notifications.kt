package io.github.akshaynexus.sonyhtcontrol

import java.io.IOException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.retryWhen
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal fun SonyHTClient.snapshots(pollIntervalMs: Long): Flow<SonyHTState> {
    require(pollIntervalMs >= 100) { "Poll at most once per 100 ms" }
    val polls = flow {
        while (true) {
            emit(Unit)
            delay(pollIntervalMs)
        }
    }
    return merge(polls, notifications().map { Unit })
        .conflate().map { read() }.distinctUntilChanged()
}

internal fun events(client: OkHttpClient, address: String): Flow<SonyHTNotification> =
    SonyHTNotification.entries.groupBy { it.service }.map { (service, offered) ->
        subscription(client, "ws://$address/sony/$service", offered.associateBy { it.wire })
    }.merge()

private fun request(id: Int, enabled: JSONArray): String {
    val params = JSONObject().put("enabled", enabled).put("disabled", JSONArray())
    return JSONObject().put("id", id).put("method", "switchNotifications")
        .put("version", "1.0").put("params", JSONArray().put(params)).toString()
}

private fun subscription(
    client: OkHttpClient, url: String, events: Map<String, SonyHTNotification>,
): Flow<SonyHTNotification> = callbackFlow {
    val socket = client.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            webSocket.send(request(1, JSONArray()))
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) = onMessage(webSocket, bytes.utf8())

        override fun onMessage(webSocket: WebSocket, text: String) {
            val packet = try { JSONObject(text) } catch (_: JSONException) { return }
            if (packet.has("error")) {
                close()
                return
            }
            events[packet.text("method")]?.let {
                trySend(it)
                return
            }
            if (packet.optInt("id") != 1) return
            val status = packet.optJSONArray("result")?.optJSONObject(0)
            val offered = status?.optJSONArray("enabled").objects() + status?.optJSONArray("disabled").objects()
            val enabled = JSONArray()
            val seen = mutableSetOf<String>()
            for (entry in offered) {
                val name = entry.text("name") ?: continue
                val version = entry.text("version") ?: continue
                if (name in events && seen.add(name))
                    enabled.put(JSONObject().put("name", name).put("version", version))
            }
            if (enabled.length() == 0) close() else webSocket.send(request(2, enabled))
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            close(IOException("Speaker disconnected"))
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            // An HTTP rejection means this service cannot upgrade. Polling continues.
            if (response != null) close() else close(IOException("Speaker disconnected", t))
        }
    })
    awaitClose { socket.cancel() }
}.retryWhen { cause, attempt ->
    if (cause !is IOException) return@retryWhen false
    delay((5000L shl attempt.coerceAtMost(4).toInt()).coerceAtMost(60000L))
    true
}
