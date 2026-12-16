package app.blackpirate.kagaz

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private var importChannel: ImportChannel? = null
    private var picker: MethodChannel.Result? = null
    private val screenLock = DeviceScreenLock(this)
    private var foreground = false
    private val selections = mutableMapOf<String, Uri>()
    private var readerToken: String? = null
    private var reader: InputStream? = null

    private val screenOffReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) {
                importChannel?.channel?.invokeMethod("screenOff", null)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        ScreenshotSettings.apply(window, allowed = false)
        super.onCreate(savedInstanceState)
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(screenOffReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenOffReceiver, filter)
        }
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
    }

    override fun onResume() {
        super.onResume()
        foreground = true
        ScreenshotSettings.apply(window, ScreenshotSettings.allowed(this))
    }

    override fun onPause() {
        foreground = false
        ScreenshotSettings.apply(window, allowed = false)
        super.onPause()
    }

    override fun onStop() {
        if (getSystemService(KeyguardManager::class.java)?.isDeviceLocked == true) {
            importChannel?.channel?.invokeMethod("screenOff", null)
        }
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        importChannel = ImportChannel(this,
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.blackpirate.kagaz/auto-import")
        ).also { it.register() }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.blackpirate.kagaz/device")
            .setMethodCallHandler { call, result ->
                if (screenLock.handle(call, result)) return@setMethodCallHandler
                if (call.method == "screenshotsAllowed") {
                    result.success(ScreenshotSettings.allowed(this))
                    return@setMethodCallHandler
                }
                if (call.method == "setScreenshotsAllowed") {
                    val allowed = call.arguments as? Boolean
                    if (allowed == null || !ScreenshotSettings.save(this, allowed)) {
                        result.error("screenshots_setting", "The screenshot setting could not be saved.", null)
                    } else {
                        ScreenshotSettings.apply(window, foreground && allowed)
                        result.success(null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "pick") {
                    pick(result)
                    return@setMethodCallHandler
                }
                if (call.method == "copyDocumentValue") {
                    try {
                        val clip = ClipData.newPlainText("Kagaz", call.arguments as String)
                        clip.description.extras = PersistableBundle().apply {
                            putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                        }
                        requireNotNull(getSystemService(ClipboardManager::class.java)).setPrimaryClip(clip)
                        result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
                    } catch (_: Exception) {
                        result.error("clipboard_unavailable", "Could not copy the value.", null)
                    }
                    return@setMethodCallHandler
                }
                io.execute {
                    try {
                        val token = call.arguments as? String
                        val value: Any? = when (call.method) {
                            "header" -> open(token).use { input ->
                                val bytes = ByteArray(512)
                                var count = 0
                                while (count < bytes.size) {
                                    val read = input.read(bytes, count, bytes.size - count)
                                    if (read < 0) break
                                    count += read
                                }
                                bytes.copyOf(count)
                            }
                            "beginRead" -> {
                                closeReader()
                                reader = open(token)
                                readerToken = token
                                null
                            }
                            "readChunk" -> {
                                require(readerToken == token && reader != null)
                                val buffer = ByteArray(64 * 1024)
                                val count = reader!!.read(buffer)
                                if (count < 0) null else buffer.copyOf(count)
                            }
                            "endRead" -> {
                                if (readerToken == token) closeReader()
                                null
                            }
                            "release" -> {
                                if (token == null || readerToken == token) closeReader()
                                if (token == null) selections.clear() else selections.remove(token)
                                null
                            }
                            else -> {
                                runOnUiThread { result.notImplemented() }
                                return@execute
                            }
                        }
                        runOnUiThread { result.success(value) }
                    } catch (_: Exception) {
                        runOnUiThread {
                            result.error("file_unavailable", "Choose the file again.", null)
                        }
                    }
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun pick(result: MethodChannel.Result) {
        if (picker != null) {
            result.error("picker_busy", "The file picker is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            picker = result
            startActivityForResult(intent, PICK_FILE)
        } catch (_: Exception) {
            picker = null
            result.error("picker_unavailable", "The system file picker is unavailable.", null)
        }
    }

    @Deprecated("Flutter plugins and the system picker deliver results through this callback.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (screenLock.activityResult(requestCode, resultCode)) return
        if (importChannel?.activityResult(requestCode, resultCode, data) == true) return
        if (requestCode != PICK_FILE) return
        val result = picker ?: return
        picker = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(emptyList<Any>())
            return
        }
        val uris = buildSet<Uri> {
            data.data?.let { add(it) }
            data.clipData?.let { clip ->
                for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let { add(it) }
            }
        }
        io.execute {
            try {
                val batch = mutableMapOf<String, Uri>()
                val records = uris.map { uri ->
                    val token = UUID.randomUUID().toString()
                    batch[token] = uri
                    describe(token, uri)
                }
                selections.putAll(batch)
                runOnUiThread { result.success(records) }
            } catch (_: Exception) {
                runOnUiThread { result.error("file_unavailable", "Choose the files again.", null) }
            }
        }
    }

    private fun describe(token: String, uri: Uri): Map<String, Any?> {
        require(uri.scheme == "content")
        val record = contentResolver.query(
            uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null
        )?.use { cursor ->
            if (!cursor.moveToFirst()) null
            else {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameIndex < 0 || cursor.isNull(nameIndex)) {
                    "Attachment"
                } else {
                    cursor.getString(nameIndex)
                }
                val size = if (sizeIndex < 0 || cursor.isNull(sizeIndex)) -1L else cursor.getLong(sizeIndex)
                name to size
            }
        }
        val size = if (record != null && record.second >= 0) record.second
            else contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
        return mapOf("id" to token, "name" to (record?.first ?: "Attachment"), "size" to size, "mime" to contentResolver.getType(uri))
    }

    private fun open(token: String?): InputStream {
        val uri = requireNotNull(selections[token])
        return requireNotNull(contentResolver.openInputStream(uri))
    }

    private fun closeReader() {
        val active = reader
        reader = null
        readerToken = null
        active?.close()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(ImportChannel.NOTIFICATION_LAUNCH, false)) {
            importChannel?.channel?.invokeMethod("lock", null)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        importChannel?.permissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        unregisterReceiver(screenOffReceiver)
        screenLock.close()
        importChannel?.close()
        io.execute { runCatching { closeReader() }; selections.clear() }
        io.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val PICK_FILE = 919
    }
}
