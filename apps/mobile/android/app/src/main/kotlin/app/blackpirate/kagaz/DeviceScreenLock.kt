package app.blackpirate.kagaz

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class DeviceScreenLock(private val activity: Activity) {
    private val keyguard get() = activity.getSystemService(KeyguardManager::class.java)
    private val preferences get() =
        activity.getSharedPreferences("kagaz.screen-lock", Context.MODE_PRIVATE)

    private data class Request(
        val account: String,
        val value: ByteArray?,
        val result: MethodChannel.Result,
    )

    private var pending: Request? = null
    private var cancellation: CancellationSignal? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "screenLockAvailable" -> result.success(keyguard?.isDeviceSecure == true)
            "readScreenLockKey", "writeScreenLockKey", "deleteScreenLockKey" -> {
                val account = call.argument<String>("account")
                val value = call.argument<ByteArray>("key")
                try {
                    require(account != null && account.matches(Regex("[A-Za-z0-9_-]{1,100}")))
                    when (call.method) {
                        "deleteScreenLockKey" -> {
                            require(pending == null)
                            keyStore().deleteEntry(alias(account))
                            check(preferences.edit().remove(account).commit())
                            result.success(null)
                        }
                        "readScreenLockKey" -> {
                            if (preferences.contains(account)) request(Request(account, null, result))
                            else result.success(null)
                        }
                        else -> {
                            require(value?.size == 32)
                            request(Request(account, value, result))
                        }
                    }
                } catch (_: Exception) {
                    value?.fill(0)
                    result.error("screen_lock_unavailable", "Device screen lock is unavailable.", null)
                }
            }
            else -> return false
        }
        return true
    }

    @Suppress("DEPRECATION")
    private fun request(request: Request) {
        check(pending == null)
        val manager = requireNotNull(keyguard)
        check(manager.isDeviceSecure)
        pending = request
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val signal = CancellationSignal()
                cancellation = signal
                BiometricPrompt.Builder(activity)
                    .setTitle("Verify screen lock")
                    .setAllowedAuthenticators(BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    .build()
                    .authenticate(signal, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                            complete(request, authenticated = true)
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                            complete(request, authenticated = false)
                        }
                    })
            } else {
                val intent = requireNotNull(
                    manager.createConfirmDeviceCredentialIntent("Verify screen lock", "Use your screen lock for Kagaz.")
                )
                activity.startActivityForResult(intent, CONFIRM_SCREEN_LOCK)
            }
        } catch (error: Exception) {
            pending = null
            cancellation = null
            throw error
        }
    }

    fun activityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != CONFIRM_SCREEN_LOCK) return false
        pending?.let { complete(it, resultCode == Activity.RESULT_OK) }
        return true
    }

    private fun complete(request: Request, authenticated: Boolean) {
        if (pending !== request) return
        pending = null
        cancellation = null
        try {
            if (!authenticated || keyguard?.isDeviceSecure != true) {
                request.result.error("screen_lock_cancelled", "Screen lock verification was cancelled.", null)
                return
            }
            if (request.value != null) {
                write(request.account, request.value)
                request.result.success(null)
            } else {
                val key = read(request.account)
                try {
                    request.result.success(key)
                } finally {
                    key?.fill(0)
                }
            }
        } catch (_: Exception) {
            request.result.error("screen_lock_failed", "The device could not open the protected key.", null)
        } finally {
            request.value?.fill(0)
        }
    }

    fun close() {
        pending?.value?.fill(0)
        pending = null
        cancellation?.cancel()
        cancellation = null
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun alias(account: String) = "kagaz.device-screen-lock.v1.$account"

    private fun aad(account: String) = alias(account).toByteArray(Charsets.UTF_8)

    @Suppress("DEPRECATION")
    private fun newKey(account: String): SecretKey {
        val parameters = KeyGenParameterSpec.Builder(
            alias(account), KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            parameters.setUserAuthenticationParameters(10, KeyProperties.AUTH_DEVICE_CREDENTIAL)
        } else {
            parameters.setUserAuthenticationValidityDurationSeconds(10)
        }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(parameters.build())
            generateKey()
        }
    }

    private fun write(account: String, key: ByteArray) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        // A fresh enrollment replaces any key invalidated by screen lock changes.
        val wrapping = newKey(account)
        cipher.init(Cipher.ENCRYPT_MODE, wrapping)
        cipher.updateAAD(aad(account))
        val encrypted = cipher.doFinal(key)
        check(cipher.iv.size == 12)
        val encoded = Base64.encodeToString(cipher.iv + encrypted, Base64.NO_WRAP)
        check(preferences.edit().putString(account, encoded).commit())
    }

    private fun read(account: String): ByteArray? {
        val encoded = preferences.getString(account, null) ?: return null
        val packed = Base64.decode(encoded, Base64.NO_WRAP)
        require(packed.size == 12 + 32 + 16)
        val wrapping = keyStore().getKey(alias(account), null) as SecretKey
        return Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE, wrapping, GCMParameterSpec(128, packed, 0, 12))
            updateAAD(aad(account))
            doFinal(packed, 12, packed.size - 12)
        }
    }

    private companion object {
        const val CONFIRM_SCREEN_LOCK = 922
    }
}
