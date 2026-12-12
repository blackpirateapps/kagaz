package app.blackpirate.kagaz

import org.json.JSONArray
import org.json.JSONObject
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException

internal enum class ImportPhase(val label: String) {
    SCAN("Folder scan"),
    SCHEDULE("Schedule work"),
    START("Start upload worker"),
    SOURCE("Read source"),
    ENCRYPT("Encrypt"),
    STATUS("Check reservation"),
    RESERVE("Reserve upload"),
    SEND("Send ciphertext"),
    FINALIZE("Finalize upload"),
    FINISH("Finish upload batch");
}

internal object ImportDiagnostics {
    private const val LIMIT = 12
    private val reasons = setOf(
        "started", "complete", "paused", "network", "auth", "permission", "source_changed",
        "filtered", "missing", "unknown_size", "file_size", "incomplete", "unavailable",
        "not_found", "reservation_expired", "server", "quota", "reservation", "upload",
        "dns", "tls", "timeout", "connect", "io", "linkage", "missing_library",
        "missing_class", "missing_method", "missing_field", "initialization", "unexpected",
        "object_missing", "invalid_length", "object_size_mismatch", "invalid_state", "invalid_argument",
    )

    fun reason(value: String): String = value.takeIf(reasons::contains) ?: "unexpected"

    fun exception(error: Throwable): String = when (error) {
        is UnknownHostException -> "dns"
        is SSLException -> "tls"
        is SocketTimeoutException -> "timeout"
        is ConnectException -> "connect"
        is UnsatisfiedLinkError -> "missing_library"
        is NoClassDefFoundError -> "missing_class"
        is NoSuchMethodError -> "missing_method"
        is NoSuchFieldError -> "missing_field"
        is ExceptionInInitializerError -> "initialization"
        is LinkageError -> "linkage"
        is SecurityException -> "permission"
        is IllegalStateException -> "invalid_state"
        is IllegalArgumentException -> "invalid_argument"
        is java.io.IOException -> "io"
        else -> "unexpected"
    }

    fun append(previous: String?, phase: ImportPhase, code: String, status: Int?, now: Long): String {
        val history = events(previous).toMutableList()
        val next = Event(now, phase, reason(code), status?.takeIf { it in 100..599 })
        val last = history.lastOrNull()
        if (last?.phase == next.phase && last.code == next.code && last.status == next.status) {
            history.removeAt(history.lastIndex)
        }
        history.add(next)
        return JSONArray(history.takeLast(LIMIT).map { event ->
            JSONObject()
                .put("time", event.time)
                .put("phase", event.phase.name)
                .put("code", event.code)
                .put("status", event.status)
        }).toString()
    }

    fun events(value: String?): List<Event> {
        val json = runCatching { JSONArray(value ?: "[]") }.getOrNull() ?: return emptyList()
        return (maxOf(0, json.length() - LIMIT) until json.length()).mapNotNull { i ->
            val entry = json.optJSONObject(i) ?: return@mapNotNull null
            val phase = ImportPhase.entries.firstOrNull { it.name == entry.optString("phase") }
                ?: return@mapNotNull null
            Event(entry.optLong("time"), phase, reason(entry.optString("code")),
                entry.optInt("status").takeIf { it in 100..599 })
        }
    }

    data class Event(val time: Long, val phase: ImportPhase, val code: String, val status: Int?)
}
