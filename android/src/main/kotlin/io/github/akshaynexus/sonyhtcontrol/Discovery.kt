package io.github.akshaynexus.sonyhtcontrol

import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

private const val TARGET = "urn:schemas-sony-com:service:ScalarWebAPI:1"

internal fun isSonyResponse(response: String): Boolean {
    val headers = response.substringBefore("\r\n\r\n").split("\r\n")
    return headers.first().startsWith("HTTP/1.1 200 ") &&
        headers.drop(1).firstOrNull { it.startsWith("st:", ignoreCase = true) }
            ?.substringAfter(':')?.trim().equals(TARGET, ignoreCase = true)
}

internal suspend fun discoverSpeakers(timeoutMs: Long): List<SonyHTDevice> = withContext(Dispatchers.IO) {
    val devices = ConcurrentHashMap<String, SonyHTDevice>()
    val hosts = mutableSetOf<String>()
    val search = listOf(
        "M-SEARCH * HTTP/1.1", "HOST: 239.255.255.250:1900", "MAN: \"ssdp:discover\"",
        "MX: 2", "ST: $TARGET", "", "",
    ).joinToString("\r\n").toByteArray()
    withTimeoutOrNull(timeoutMs) {
        DatagramSocket().use { socket ->
            socket.soTimeout = timeoutMs.coerceIn(1, 150).toInt()
            socket.send(DatagramPacket(search, search.size, InetAddress.getByName("239.255.255.250"), 1900))
            val buffer = ByteArray(4096)
            while (isActive) {
                val reply = DatagramPacket(buffer, buffer.size)
                try {
                    socket.receive(reply)
                } catch (_: SocketTimeoutException) {
                    continue
                }
                // Use the packet sender, never a LOCATION URL supplied in the reply.
                val host = reply.address.hostAddress ?: continue
                if (!isSonyResponse(String(buffer, 0, reply.length, Charsets.UTF_8)) || !hosts.add(host)) continue
                launch {
                    try {
                        val device = SonyHTClient(host).identify()
                        devices.putIfAbsent(device.id, device)
                    } catch (_: IOException) {
                        // An advertised Sony service may be unrelated to audio control.
                    }
                }
            }
        }
    }
    devices.values.sortedBy { it.name }
}
