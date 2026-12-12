package app.blackpirate.kagaz

import com.sun.jna.NativeLibrary
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.File
import java.io.InputStream
import java.security.MessageDigest

class ImportCipherTest {
    private val account = encoded(ByteArray(16) { 1 })
    private val id = encoded(ByteArray(16) { 2 })
    private val keyId = encoded(ByteArray(16) { 3 })
    private val sodium = NativeLibrary.getInstance("sodium")

    private fun keys(): Pair<ByteArray, ByteArray> {
        val public = ByteArray(32)
        val private = ByteArray(32)
        val seed = ByteArray(32) { it.toByte() }
        assertEquals(0, sodium.getFunction("crypto_box_seed_keypair").invokeInt(arrayOf(public, private, seed)))
        return public to private
    }

    @Test
    fun createsVaultReadableEnvelopeAndSecretstream() {
        val (public, private) = keys()
        val sample = "%PDF-1.7\nKagaz interoperability fixture\n%%EOF".toByteArray()
        val file = File.createTempFile("kagaz-import", ".bin")
        try {
            val metadata = JSONObject().put("mime", "application/pdf").put("label", "Synthetic invoice")
                .put("filename", "fixture.pdf").put("size", sample.size)
            val staged = ImportCipher.encrypt(sample.inputStream(), file, account, id, keyId, public, sample.size.toLong(),
                metadata, {}, { bytes, size -> assertEquals("pdf", detectedType(bytes, size)) })
            val sealed = decoded(staged.payload.getString("sealedKey"))
            val plain = ByteArray(64)
            assertEquals(0, sodium.getFunction("crypto_box_seal_open").invokeInt(
                arrayOf(plain, sealed, sealed.size.toLong(), public, private)))
            assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(sample), staged.digest)
            assertEquals(file.length(), staged.payload.getLong("bytes"))
            assertFalse(file.readBytes().toString(Charsets.UTF_8).contains("Kagaz interoperability fixture"))
            System.getenv("KAGAZ_IMPORT_FIXTURE")?.let { path ->
                File(path).writeText(staged.payload.put("account", account).put("publicKey", encoded(public))
                    .put("privateKey", encoded(private)).put("ciphertext", encoded(file.readBytes())).toString() + "\n")
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun rejectsTruncatedGrowingAndCancelledStreams() {
        val (public, _) = keys()
        val file = File.createTempFile("kagaz-import", ".bin")
        try {
            for (size in listOf(9L, 11L)) {
                val failure = assertThrows(ImportFailure::class.java) {
                    ImportCipher.encrypt(ByteArray(10).inputStream(), file, account, id, keyId, public, size,
                        JSONObject(), {}, { _, _ -> })
                }
                assertEquals("incomplete", failure.code)
            }
            val cancelled = assertThrows(ImportFailure::class.java) {
                ImportCipher.encrypt(ByteArray(10).inputStream(), file, account, id, keyId, public, 10,
                    JSONObject(), { throw ImportFailure("paused") }, { _, _ -> })
            }
            assertEquals("paused", cancelled.code)
        } finally {
            file.delete()
        }
    }

    @Test
    fun streamsMaximumSizeWithBoundedReads() {
        val (public, _) = keys()
        val destination = File.createTempFile("kagaz-import-large", ".bin")
        var remaining = MAX_IMPORT_BYTES.toInt()
        var largestRead = 0
        val source = object : InputStream() {
            override fun read() = if (remaining == 0) -1 else { remaining--; 42 }

            override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                if (remaining == 0) return -1
                largestRead = maxOf(largestRead, length)
                val read = minOf(remaining, length)
                bytes.fill(42, offset, offset + read)
                remaining -= read
                return read
            }
        }
        try {
            ImportCipher.encrypt(source, destination, account, id, keyId, public, MAX_IMPORT_BYTES,
                JSONObject(), {}, { _, _ -> })
            assertEquals(64 * 1024, largestRead)
            assertEquals(0, remaining)
            assertEquals(MAX_IMPORT_BYTES + 28 + 401 * 21, destination.length())
        } finally {
            destination.delete()
        }
    }

    @Test
    fun onlyExplicitSyncRunsForTheActiveAccountWhenAutomaticUploadsArePaused() {
        assertEquals(true, ImportWork.allowed(automatic = false, account = account, requested = account))
        assertFalse(ImportWork.allowed(automatic = false, account = account, requested = null))
        assertEquals(true, ImportWork.allowed(automatic = true, account = account, requested = null))
        assertFalse(ImportWork.allowed(automatic = true, account = account, requested = id))
        assertFalse(ImportWork.allowed(automatic = true, account = null, requested = account))
    }

    @Test
    fun recognizesIncompleteNamesAndValidatesMagic() {
        for (name in listOf("file.pdf.PART", "scan.tmp", "scan.crdownload", ".hidden")) {
            assertEquals(name, true, temporary(name))
        }
        assertFalse(temporary("report.pdf"))
        assertEquals(null, detectedType("not a PDF".toByteArray(), 9))
        assertEquals("jpeg", detectedType(byteArrayOf(-1, -40, -1, 0), 4))
    }
}
