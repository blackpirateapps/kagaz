package app.blackpirate.kagaz

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import javax.net.ssl.SSLException

class ImportDiagnosticsTest {
    @Test
    fun recordsOnlyKnownCodesAndNumericHttpStatus() {
        val privateText = "content://provider/document/private-name"
        val stored = ImportDiagnostics.append(null, ImportPhase.SEND, privateText, 900, 10L)
        assertFalse(stored.contains(privateText))
        val event = ImportDiagnostics.events(stored).single()
        assertEquals("unexpected", event.code)
        assertNull(event.status)
        assertEquals("tls", ImportDiagnostics.exception(SSLException(privateText)))
        assertEquals("missing_library", ImportDiagnostics.exception(UnsatisfiedLinkError(privateText)))
    }

    @Test
    fun retainsTwelveRecentEventsAndUpdatesConsecutiveDuplicates() {
        var stored: String? = null
        for (time in 1L..16L) {
            val code = if (time % 2 == 0L) "auth" else "network"
            stored = ImportDiagnostics.append(stored, ImportPhase.SEND, code, 401, time)
        }
        val updated = ImportDiagnostics.append(stored, ImportPhase.SEND, "auth", 401, 17L)
        val events = ImportDiagnostics.events(updated)
        assertEquals(12, events.size)
        assertEquals(5L, events.first().time)
        assertEquals(17L, events.last().time)
        assertEquals(401, events.last().status)
    }
}
