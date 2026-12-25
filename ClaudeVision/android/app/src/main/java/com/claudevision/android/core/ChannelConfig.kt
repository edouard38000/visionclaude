package com.claudevision.android.core

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.net.URI
import java.net.URLEncoder

/** Where the computer side is (iOS ClaudeConfig.Endpoint). nil port: the scheme's default. */
data class Endpoint(val secure: Boolean, val host: String, val port: Int?)

/**
 * The computer side as Settings has it: Address, Port and Channel Token, the same
 * three fields as the iPhone app (#9). The Address takes a bare host ("mac.local",
 * "100.101.102.103", "mac.local:8790"), which talks plain http/ws on [port], or a
 * full address with a scheme ("https://mac.tailnet.ts.net" from `tailscale serve`),
 * whose https/wss makes every URL secure and whose own port (or 443) wins.
 */
data class ChannelConfig(
    val address: String = "",
    val port: Int = DEFAULT_PORT,
    val channelToken: String = "",
) {
    val addressHasScheme: Boolean get() = address.contains("://")

    val endpoint: Endpoint
        get() {
            val raw = address.trim()
            val parsed = runCatching { URI(if (raw.contains("://")) raw else "http://$raw") }.getOrNull()
            val host = parsed?.host
            if (parsed != null && !host.isNullOrEmpty()) {
                val scheme = parsed.scheme?.lowercase() ?: "http"
                val secure = scheme == "https" || scheme == "wss"
                val ownPort = parsed.port.takeIf { it > 0 }
                return Endpoint(secure, host, ownPort ?: if (secure) null else port)
            }
            return Endpoint(secure = false, host = raw, port = port)
        }

    /** What keeps anything from connecting, in words for the screen. */
    enum class Problem(val message: String) {
        ADDRESS("This address can't be used: check it for spaces and typos"),
        PORT("The port has to be a number from 1 to 65535"),
    }

    /** Whether [port] counts: not when the Address has its own or is https. No Address can have port -1. */
    val usesPort: Boolean get() = copy(port = -1).endpoint.port == -1

    /**
     * The one rule for a usable Address and Port, null when both are (#54). OkHttp
     * throws on a URL it can't read, so its own parser has the last word: it has to
     * find a host and a port, and nothing after them.
     */
    val problem: Problem?
        get() = when {
            usesPort && port !in 1..65535 -> Problem.PORT
            baseUrl.toHttpUrlOrNull().let { it == null || it != it.resolve("/") } -> Problem.ADDRESS
            else -> null
        }

    private fun url(secureScheme: String, plainScheme: String, path: String): String {
        val e = endpoint
        val portPart = e.port?.let { ":$it" } ?: ""
        return "${if (e.secure) secureScheme else plainScheme}://${e.host}$portPart$path"
    }

    val baseUrl: String get() = url("https", "http", "")
    val wsUrl: String get() = url("wss", "ws", "/ws") + tokenQuery()
    val uploadUrl: String get() = "$baseUrl/upload"
    val chatUrl: String get() = "$baseUrl/chat"
    val healthUrl: String get() = "$baseUrl/health"
    val configUrl: String get() = "$baseUrl/config"

    /** A server path (a Reply's "/voice/<id>" or "/files/<name>") as a full URL with ?token=. */
    fun fileUrl(path: String): String = baseUrl + path + tokenQuery()

    /** "Authorization: Bearer <token>", which every channel route accepts. */
    val authHeaders: Map<String, String>
        get() = if (channelToken.isEmpty()) emptyMap() else mapOf("Authorization" to "Bearer $channelToken")

    private fun tokenQuery(): String =
        if (channelToken.isEmpty()) "" else "?token=" + URLEncoder.encode(channelToken, "UTF-8").replace("+", "%20")

    companion object {
        /** The channel server's port (channel/config.ts), as on iOS. */
        const val DEFAULT_PORT = 18790
    }
}
