package app.blackpirate.kagaz

import com.sun.jna.Memory
import com.sun.jna.NativeLibrary
import com.sun.jna.NativeLong
import org.json.JSONObject
import java.io.DataOutputStream
import java.io.File
import java.io.InputStream
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

internal const val MAX_IMPORT_BYTES = 25L * 1024 * 1024
internal fun encoded(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
internal fun decoded(value: String): ByteArray = Base64.getUrlDecoder().decode(value)
internal fun randomId(length: Int = 16): String = encoded(ByteArray(length).also(SecureRandom()::nextBytes))

internal object ImportCipher {
    // Flutter's pinned sodium package supplies libsodium.so for each Android ABI.
    private val sodium by lazy {
        NativeLibrary.getInstance("sodium").also {
            check(it.getFunction("sodium_init").invokeInt(emptyArray()) >= 0)
        }
    }

    private fun call(name: String, vararg args: Any?) {
        check(sodium.getFunction(name).invokeInt(args) == 0)
    }

    private fun aad(purpose: String, account: String, id: String, keyId: String): ByteArray {
        // IDs are validated opaque ASCII, so the encoding matches Dart jsonEncode.
        require(listOf(account, id, keyId).all { it.matches(Regex("[A-Za-z0-9_-]{22,128}")) })
        return """["kagaz",1,"$purpose","$account",null,"$id","$keyId"]""".toByteArray(Charsets.UTF_8)
    }

    data class Staged(val payload: JSONObject, val digest: ByteArray)

    fun encrypt(
        source: InputStream,
        destination: File,
        account: String,
        id: String,
        keyId: String,
        publicKey: ByteArray,
        size: Long,
        metadata: JSONObject,
        checkActive: () -> Unit,
        verifyHeader: (ByteArray, Int) -> Unit,
    ): Staged {
        require(publicKey.size == 32 && size in 1..MAX_IMPORT_BYTES)
        val key = ByteArray(32).also(SecureRandom()::nextBytes)
        val wrappedPlain = ByteArray(64)
        val buffer = ByteArray(64 * 1024)
        val digest = MessageDigest.getInstance("SHA-256")
        try {
            val context = aad("import-file-key", account, id, keyId)
            val contextHash = ByteArray(32)
            call("crypto_generichash", contextHash, NativeLong(32), context, context.size.toLong(), null, NativeLong(0))
            contextHash.copyInto(wrappedPlain)
            key.copyInto(wrappedPlain, destinationOffset = 32)
            val wrapped = ByteArray(112)
            call("crypto_box_seal", wrapped, wrappedPlain, wrappedPlain.size.toLong(), publicKey)

            val length = (sodium.getFunction("crypto_secretstream_xchacha20poly1305_statebytes")
                .invoke(NativeLong::class.java, emptyArray()) as NativeLong).toLong()
            val fileAad = aad("import-file", account, id, keyId)
            val cipher = ByteArray(buffer.size + 17)
            Memory(length).use { state ->
                val header = ByteArray(24)
                call("crypto_secretstream_xchacha20poly1305_init_push", state, header, key)
                try {
                    DataOutputStream(destination.outputStream().buffered()).use { output ->
                        output.write(byteArrayOf(0x4b, 0x47, 0x5a, 0x01))
                        output.write(header)
                        var remaining = size
                        while (remaining > 0) {
                            checkActive()
                            val count = minOf(remaining, buffer.size.toLong()).toInt()
                            var offset = 0
                            while (offset < count) {
                                val read = source.read(buffer, offset, count - offset)
                                if (read <= 0) throw ImportFailure("incomplete", true)
                                offset += read
                            }
                            if (remaining == size) verifyHeader(buffer, count)
                            digest.update(buffer, 0, count)
                            call("crypto_secretstream_xchacha20poly1305_push", state, cipher, null,
                                buffer, count.toLong(), fileAad, fileAad.size.toLong(), 0.toByte())
                            output.writeInt(count + 17)
                            output.write(cipher, 0, count + 17)
                            remaining -= count
                        }
                        if (source.read() != -1) throw ImportFailure("incomplete", true)
                        call("crypto_secretstream_xchacha20poly1305_push", state, cipher, null,
                            null, 0L, fileAad, fileAad.size.toLong(), 3.toByte())
                        output.writeInt(17)
                        output.write(cipher, 0, 17)
                    }
                } finally {
                    state.clear()
                }
            }
            val nonce = ByteArray(24).also(SecureRandom()::nextBytes)
            val plain = metadata.toString().toByteArray(Charsets.UTF_8)
            val encrypted = ByteArray(plain.size + 16)
            val metadataAad = aad("import-metadata", account, id, keyId)
            try {
                call("crypto_aead_xchacha20poly1305_ietf_encrypt", encrypted, null, plain, plain.size.toLong(),
                    metadataAad, metadataAad.size.toLong(), null, nonce, key)
            } finally {
                plain.fill(0)
            }
            val payload = JSONObject()
                .put("id", id).put("keyId", keyId).put("bytes", destination.length())
                .put("sealedKey", encoded(wrapped)).put("metadata", encoded(nonce + encrypted))
            return Staged(payload, digest.digest())
        } finally {
            key.fill(0)
            wrappedPlain.fill(0)
            buffer.fill(0)
        }
    }
}

internal class ImportFailure(
    val code: String,
    val retryable: Boolean = false,
    val diagnostic: String = code,
    val httpStatus: Int? = null,
) : Exception(code)
