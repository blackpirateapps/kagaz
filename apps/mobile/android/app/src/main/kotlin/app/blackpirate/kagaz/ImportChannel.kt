package app.blackpirate.kagaz

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.work.ExistingWorkPolicy
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import kotlin.concurrent.withLock

internal class ImportChannel(private val activity: MainActivity, val channel: MethodChannel) {
    private val io = Executors.newSingleThreadExecutor()
    private var picking: Pair<Map<*, *>, MethodChannel.Result>? = null
    private var notification: Pair<Map<*, *>, MethodChannel.Result>? = null
    private val context = activity.applicationContext
    private val provider = ImportFolders(context.contentResolver)

    fun register() = channel.setMethodCallHandler { call, reply ->
        when (call.method) {
            "folder" -> pick(call, reply)
            "notifications" -> notification(call, reply)
            "account", "status", "configure", "provision", "device", "remove", "pause",
            "importExisting", "reimport", "retry", "sync", "signOut", "diagnostics" -> run(call.method, arguments(call), reply)
            else -> reply.notImplemented()
        }
    }

    private fun arguments(call: MethodCall) = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()

    private fun pick(call: MethodCall, reply: MethodChannel.Result) {
        if (picking != null) {
            reply.error("unavailable", null, null)
            return
        }
        picking = arguments(call) to reply
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, PICK_FOLDER)
        } catch (_: Exception) {
            picking = null
            reply.error("unavailable", null, null)
        }
    }

    fun activityResult(requestCode: Int, resultCode: Int, intent: Intent?): Boolean {
        if (requestCode != PICK_FOLDER) return false
        val (args, reply) = picking ?: return true
        picking = null
        val uri = intent?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            reply.success(null)
        } else {
            run("enroll", args + ("tree" to uri), reply)
        }
        return true
    }

    private fun notification(call: MethodCall, reply: MethodChannel.Result) {
        val args = arguments(call)
        if (args["value"] == true && Build.VERSION.SDK_INT >= 33 &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            if (notification != null) {
                reply.error("unavailable", null, null)
                return
            }
            notification = args to reply
            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
        } else {
            run("notifications", args, reply)
        }
    }

    fun permissionResult(requestCode: Int, results: IntArray) {
        if (requestCode != REQUEST_NOTIFICATIONS) return
        val (args, reply) = notification ?: return
        notification = null
        run("notifications", args + ("value" to (results.firstOrNull() == PackageManager.PERMISSION_GRANTED)), reply)
    }

    private fun run(method: String, args: Map<*, *>, reply: MethodChannel.Result) {
        io.execute {
            try {
                val value = ImportStore(context).use { store ->
                    if (method == "status") {
                        verifyAccount(store, args)
                        store.status(context)
                    } else if (method == "diagnostics") {
                        verifyAccount(store, args)
                        null
                    } else if (method == "device") {
                        verifyAccount(store, args)
                        device(store)
                    } else {
                        if (method == "account" && store.get("account") == args["account"]) {
                            if (store.preferences().optBoolean("enabled")) ImportWork.scan(context)
                        } else if (method == "sync") {
                            verifyAccount(store, args)
                            store.recordImportEvent(ImportPhase.SCHEDULE, "started")
                            try {
                                ImportWork.scan(context, args["account"] as String)
                            } catch (error: Exception) {
                                store.recordImportEvent(ImportPhase.SCHEDULE, ImportDiagnostics.exception(error))
                                throw error
                            }
                        } else {
                            ImportWork.interrupt()
                            ImportWork.mutex.withLock { change(store, method, args) }
                        }
                        null
                    }
                }
                activity.runOnUiThread {
                    if (method == "diagnostics") {
                        try {
                            activity.startActivity(Intent(activity, ImportDiagnosticsActivity::class.java)
                                .putExtra(ImportDiagnosticsActivity.DARK_MODE, args["dark"] == true))
                        } catch (_: Exception) {
                            reply.error("unavailable", null, null)
                            return@runOnUiThread
                        }
                    }
                    reply.success(value)
                }
            } catch (failure: ImportFailure) {
                activity.runOnUiThread { reply.error(failure.code, null, null) }
            } catch (_: SecurityException) {
                activity.runOnUiThread { reply.error("permission", null, null) }
            } catch (_: Exception) {
                activity.runOnUiThread { reply.error("unavailable", null, null) }
            }
        }
    }

    private fun verifyAccount(store: ImportStore, args: Map<*, *>) {
        if (store.get("account") == null || store.get("account") != args["account"]) throw ImportFailure("account")
    }

    private fun device(store: ImportStore): String = synchronized(this) {
        store.get("device") ?: randomId().also { store.set("device", it) }
    }

    private fun change(store: ImportStore, method: String, args: Map<*, *>) {
        if (method == "account" || method == "signOut") {
            if (method == "signOut" && store.get("account") != args["account"]) return
            if (store.get("account") != args["account"] || method == "signOut") {
                ImportWork.cancel(context)
                for (folder in store.folderList()) runCatching { provider.release(folder.uri) }
                store.reset()
                if (method == "account") store.set("account", args["account"] as String)
            }
            return
        }
        verifyAccount(store, args)
        val prefs = store.preferences()
        when (method) {
            "configure" -> {
                when (val key = args["key"] as String) {
                    "minutes" -> prefs.put(key, (args["value"] as Int).also { require(it in listOf(15, 30, 60)) })
                    "enabled", "wifi", "recursive", "existing" -> prefs.put(key, args["value"] as Boolean)
                    "types" -> prefs.put(key, JSONArray((args["value"] as List<*>).also {
                        require(it.isNotEmpty() && it.all { type -> type in listOf("pdf", "jpeg", "png") })
                    }))
                    else -> throw ImportFailure("unavailable")
                }
                store.set("settings", prefs.toString())
            }
            "provision" -> {
                val credentials = JSONObject()
                for (name in listOf("origin", "token", "keyId", "publicKey", "expiresAt")) {
                    credentials.put(name, requireNotNull(args[name]))
                }
                store.credential(credentials)
                store.delete("authRequired")
            }
            "enroll" -> enroll(store, args, prefs)
            "remove" -> {
                val folder = folder(store, args)
                store.remove(folder)
                provider.release(folder.uri)
            }
            "pause" -> store.pause(folder(store, args).id, args["value"] == true)
            "importExisting" -> {
                val folder = folder(store, args)
                if (folder.paused || folder.denied) throw ImportFailure("permission")
                if (store.queueExisting(folder, System.currentTimeMillis()) > 0) {
                    ImportWork.scan(context, args["account"] as String)
                }
            }
            "reimport" -> {
                val folder = folder(store, args)
                store.transaction {
                    val now = System.currentTimeMillis()
                    provider.scan(folder.uri, prefs.optBoolean("recursive", true), {}) { source ->
                        store.observe(folder, source, "waiting", now, reimport = true)
                    }
                }
            }
            "retry" -> store.db.execSQL("""UPDATE queue SET state='waiting',attempts=0,retry_at=0,error=NULL
                WHERE state='failed'""")
            "notifications" -> store.set("settings", prefs.put("notifications", args["value"] == true).toString())
        }
        if (method == "configure" && args["key"] == "enabled" && !prefs.optBoolean("enabled")) {
            ImportWork.cancel(context)
        }
        if (method == "configure" && args["key"] == "wifi") {
            val wifi = prefs.optBoolean("wifi", true)
            store.nextUploadAt()?.let { readyAt ->
                ImportWork.refreshManualNetwork(context, wifi, readyAt, args["account"] as String)
                if (prefs.optBoolean("enabled")) ImportWork.upload(context, wifi, readyAt, ExistingWorkPolicy.REPLACE)
            }
        }
        if (method == "retry" || method == "provision" || method == "enroll" ||
            method == "reimport" || method == "pause" || method == "configure") {
            ImportWork.schedule(context, prefs)
        }
    }

    private fun folder(store: ImportStore, args: Map<*, *>): WatchedTree =
        store.folderList().firstOrNull { it.id == args["id"] } ?: throw ImportFailure("unavailable")

    private fun enroll(store: ImportStore, args: Map<*, *>, prefs: JSONObject) {
        val tree = args["tree"] as Uri
        val previous = args["id"]?.let { folder(store, args) }
        val duplicate = store.folderList().firstOrNull { it.uri == tree }
        if (duplicate != null && duplicate.id != previous?.id) throw ImportFailure("duplicate")
        provider.take(tree)
        try {
            if (previous?.uri == tree) {
                provider.rootName(tree)
                store.deny(previous.id, false)
            } else {
                val next = WatchedTree(randomId(), tree, provider.rootName(tree), previous?.paused ?: false, false)
                store.transaction {
                    store.addFolder(next)
                    val include = args["existing"] == true
                    val now = System.currentTimeMillis()
                    // Baseline descendants as well, so enabling recursion later never
                    // turns enrollment-time subfolder contents into new files.
                    provider.scan(tree, true, {}) { source ->
                        val queue = include && (!source.nested || prefs.optBoolean("recursive", true))
                        store.observe(next, source, if (queue) "waiting" else "baseline", now)
                    }
                }
                if (previous != null) {
                    store.remove(previous)
                    provider.release(previous.uri)
                }
            }
        } catch (error: Exception) {
            if (previous?.uri != tree && store.folderList().none { it.uri == tree }) {
                runCatching { provider.release(tree) }
            }
            throw error
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        io.shutdown()
    }

    companion object {
        private const val PICK_FOLDER = 920
        private const val REQUEST_NOTIFICATIONS = 921
        const val NOTIFICATION_LAUNCH = "kagaz_import_notification"
    }
}
