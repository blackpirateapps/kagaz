package app.blackpirate.kagaz

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.Data
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.net.URI
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.ReentrantLock
import javax.net.ssl.HttpsURLConnection
import kotlin.concurrent.withLock
import kotlin.random.Random

internal object ImportWork {
    val mutex = ReentrantLock()
    val epoch = AtomicLong()
    val request = AtomicReference<HttpsURLConnection?>()

    fun interrupt() {
        epoch.incrementAndGet()
        request.get()?.disconnect()
    }
    private const val periodic = "kagaz-auto-import-periodic"
    private const val opportunisticScan = "kagaz-auto-import-scan"
    private const val uploads = "kagaz-auto-import-upload"
    private const val manualScan = "kagaz-manual-import-scan"
    private const val manualUpload = "kagaz-manual-import-upload"
    private const val manualTag = "kagaz-manual-import"
    const val requestedAccount = "requestedAccount"

    fun allowed(automatic: Boolean, account: String?, requested: String?): Boolean =
        account != null && (if (requested == null) automatic else requested == account)

    fun schedule(context: Context, preferences: JSONObject) {
        if (!preferences.optBoolean("enabled")) {
            cancel(context, includeManual = false)
            return
        }
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(periodic,
            ExistingPeriodicWorkPolicy.UPDATE, PeriodicWorkRequestBuilder<ImportScanWorker>(
                preferences.optInt("minutes", 15).toLong(), TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build()).build())
        scan(context)
    }

    fun scan(context: Context, account: String? = null) {
        val request = OneTimeWorkRequestBuilder<ImportScanWorker>()
            .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
        if (account != null) request.addTag(manualTag).setInputData(manualInput(account))
        WorkManager.getInstance(context).enqueueUniqueWork(
            if (account == null) opportunisticScan else manualScan, ExistingWorkPolicy.KEEP, request.build())
    }

    fun upload(
        context: Context,
        wifi: Boolean,
        readyAt: Long,
        policy: ExistingWorkPolicy = ExistingWorkPolicy.KEEP,
        account: String? = null,
    ) {
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(if (wifi) NetworkType.UNMETERED else NetworkType.CONNECTED)
            .setRequiresBatteryNotLow(true).build()
        val request = OneTimeWorkRequestBuilder<ImportUploadWorker>()
            .setInitialDelay((readyAt - System.currentTimeMillis()).coerceAtLeast(0), TimeUnit.MILLISECONDS)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .setConstraints(constraints)
        if (account != null) request.addTag(manualTag).setInputData(manualInput(account))
        WorkManager.getInstance(context).enqueueUniqueWork(
            if (account == null) uploads else manualUpload, policy, request.build())
            .result.get(15, TimeUnit.SECONDS)
    }

    private fun manualInput(account: String): Data =
        Data.Builder().putString(requestedAccount, account).build()

    fun manualPending(context: Context): Boolean =
        WorkManager.getInstance(context).getWorkInfosByTag(manualTag).get().any { !it.state.isFinished }

    fun diagnosticJobs(context: Context): List<Pair<String, String>> {
        val manager = WorkManager.getInstance(context)
        return listOf(
            manualScan to "Manual scan",
            manualUpload to "Manual upload",
            periodic to "Periodic scan",
            opportunisticScan to "Automatic scan",
            uploads to "Automatic upload",
        ).map { (name, label) ->
            val jobs = manager.getWorkInfosForUniqueWork(name).get(2, TimeUnit.SECONDS)
            val active = jobs.filterNot { it.state.isFinished }
            val running = active.firstOrNull { it.state == androidx.work.WorkInfo.State.RUNNING }
            val job = running ?: active.firstOrNull()
            val display = when {
                job != null -> "${job.state.name.lowercase()} (runs ${job.runAttemptCount})"
                jobs.isEmpty() -> "no requests"
                else -> "no active request · ${jobs.count { it.state == androidx.work.WorkInfo.State.FAILED }} failed"
            }
            label to display
        }
    }

    fun refreshManualNetwork(context: Context, wifi: Boolean, readyAt: Long, account: String) {
        val manager = WorkManager.getInstance(context)
        if (manager.getWorkInfosForUniqueWork(manualUpload).get().any { !it.state.isFinished }) {
            upload(context, wifi, readyAt, ExistingWorkPolicy.REPLACE, account)
        }
    }

    fun cancel(context: Context, includeManual: Boolean = true) {
        val manager = WorkManager.getInstance(context)
        listOf(periodic, opportunisticScan, uploads).forEach(manager::cancelUniqueWork)
        if (includeManual) manager.cancelAllWorkByTag(manualTag)
    }

    fun connected(context: Context, wifi: Boolean): Boolean {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        val capabilities = manager?.getNetworkCapabilities(manager.activeNetwork) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            (!wifi || (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)))
    }
}

class ImportScanWorker(context: Context, parameters: WorkerParameters) : Worker(context, parameters) {
    override fun doWork(): Result = ImportWork.mutex.withLock {
        val epoch = ImportWork.epoch.get()
        val requested = inputData.getString(ImportWork.requestedAccount)
        val check = { if (isStopped || epoch != ImportWork.epoch.get()) throw ImportFailure("paused") }
        var phase = ImportPhase.SCAN
        try {
            ImportStore(applicationContext).use { store ->
                val prefs = store.preferences()
                if (!ImportWork.allowed(prefs.optBoolean("enabled"), store.get("account"), requested)) return Result.success()
                val provider = ImportFolders(applicationContext.contentResolver)
                val started = System.currentTimeMillis()
                var success = true
                store.set("activity", "scanning")
                store.checkpoint(phase)
                store.recordImportEvent(phase, "started")
                try {
                    for (folder in store.folderList().filterNot { it.paused }) {
                        check()
                        try {
                            provider.scan(folder.uri, prefs.optBoolean("recursive", true), check) { source ->
                                val type = typeHint(source)
                                if (type == null || type in ImportStore.types(prefs)) {
                                    store.observe(folder, source, "waiting", started)
                                }
                            }
                            store.deny(folder.id, false)
                        } catch (_: SecurityException) {
                            success = false
                            store.deny(folder.id, true)
                        } catch (failure: ImportFailure) {
                            if (failure.code != "permission") throw failure
                            success = false
                            store.deny(folder.id, true)
                        } catch (_: IllegalArgumentException) {
                            success = false
                            store.deny(folder.id, true)
                        }
                    }
                    store.set("lastScan", System.currentTimeMillis().toString())
                    store.set("scanSucceeded", success.toString())
                } finally {
                    store.set("activity", "idle")
                }
                check()
                store.recordImportEvent(phase, if (success) "complete" else "permission")
                phase = ImportPhase.SCHEDULE
                store.checkpoint(phase)
                store.nextUploadAt()?.let { readyAt ->
                    if (store.credentialReady()) {
                        ImportWork.upload(applicationContext, prefs.optBoolean("wifi", true), readyAt, account = requested)
                    } else {
                        store.set("authRequired", "true")
                        store.recordImportEvent(phase, "auth")
                    }
                }
                Result.success()
            }
        } catch (failure: ImportFailure) {
            if (requested != null && failure.code == "paused") Result.retry() else Result.success()
        } catch (error: Exception) {
            runCatching {
                ImportStore(applicationContext).use {
                    it.recordImportEvent(phase, ImportDiagnostics.exception(error))
                    if (phase == ImportPhase.SCAN) {
                        it.set("activity", "scan_failed")
                        it.set("scanSucceeded", "false")
                    }
                }
            }
            Result.retry()
        }
    }
}

class ImportUploadWorker(context: Context, parameters: WorkerParameters) : Worker(context, parameters) {
    override fun doWork(): Result = ImportWork.mutex.withLock {
        val epoch = ImportWork.epoch.get()
        val requested = inputData.getString(ImportWork.requestedAccount)
        var phase = ImportPhase.START
        try {
            ImportStore(applicationContext).use { store ->
                val prefs = store.preferences()
                val owner = store.get("account") ?: return Result.success()
                if (!ImportWork.allowed(prefs.optBoolean("enabled"), owner, requested)) return Result.success()
                val checkpoint: (ImportPhase) -> Unit = { step ->
                    phase = step
                    store.checkpoint(step)
                }
                checkpoint(ImportPhase.START)
                store.recordImportEvent(phase, "started")
                val check = {
                    if (isStopped || epoch != ImportWork.epoch.get()) throw ImportFailure("paused")
                    if (!ImportWork.connected(applicationContext, prefs.optBoolean("wifi", true))) {
                        throw ImportFailure("network", true)
                    }
                }
                check()
                val credential = store.credential()
                if (credential == null || !store.credentialReady(credential)) {
                    store.set("authRequired", "true")
                    store.recordImportEvent(phase, "auth")
                    return Result.success()
                }
                val api = ImportHttp(credential.getString("origin"), credential.getString("token"), check)
                store.cleanup()
                var imported = 0
                try {
                    store.set("activity", "uploading")
                    val provider = ImportFolders(applicationContext.contentResolver)
                    for (task in store.eligible(System.currentTimeMillis(), 8)) {
                        check()
                        try {
                            if (process(store, provider, task, owner, credential, api, check, checkpoint)) imported++
                        } catch (failure: ImportFailure) {
                            if (failure.code != "paused" && failure.code != "network") {
                                store.recordImportEvent(phase, failure.diagnostic, failure.httpStatus)
                            }
                            when (failure.code) {
                                "auth" -> {
                                    store.set("authRequired", "true")
                                    break
                                }
                                "paused", "network" -> throw failure
                                "source_changed" -> store.finish(task, "changed")
                                "filtered" -> store.finish(task, "excluded")
                                "missing" -> store.finish(task, "missing")
                                else -> handleFailure(store, task, failure)
                            }
                        } catch (_: SecurityException) {
                            store.recordImportEvent(phase, "permission")
                            store.deny(task.folder, true)
                        } catch (_: FileNotFoundException) {
                            store.recordImportEvent(phase, "missing")
                            store.finish(task, "missing")
                        } catch (error: IOException) {
                            store.recordImportEvent(phase, ImportDiagnostics.exception(error))
                            handleFailure(store, task, ImportFailure("unavailable", true))
                        }
                    }
                } finally {
                    store.set("activity", "idle")
                    if (imported > 0 && prefs.optBoolean("notifications")) notify(imported)
                }
                if (store.get("authRequired") != "true") {
                    checkpoint(ImportPhase.FINISH)
                    store.recordImportEvent(phase, "complete")
                    store.nextUploadAt()?.let { readyAt ->
                        ImportWork.upload(applicationContext, prefs.optBoolean("wifi", true), readyAt,
                            ExistingWorkPolicy.APPEND_OR_REPLACE, requested)
                    }
                }
                Result.success()
            }
        } catch (failure: ImportFailure) {
            if (failure.code != "paused") recordFailure(phase, failure.diagnostic, failure.httpStatus)
            if (failure.retryable || (requested != null && failure.code == "paused")) {
                Result.retry()
            } else {
                Result.success()
            }
        } catch (error: LinkageError) {
            recordFailure(phase, ImportDiagnostics.exception(error), unavailable = true)
            Result.failure()
        } catch (error: Exception) {
            recordFailure(phase, ImportDiagnostics.exception(error))
            Result.retry()
        }
    }

    private fun recordFailure(phase: ImportPhase, code: String, httpStatus: Int? = null, unavailable: Boolean = false) {
        runCatching {
            ImportStore(applicationContext).use {
                it.recordImportEvent(phase, code, httpStatus)
                if (unavailable) it.set("activity", "upload_unavailable")
            }
        }
    }

    private fun process(store: ImportStore, provider: ImportFolders, task: ImportTask, owner: String,
        credential: JSONObject, api: ImportHttp, check: () -> Unit, checkpoint: (ImportPhase) -> Unit): Boolean {
        val stage = store.staged(task.id)
        val keyId = credential.getString("keyId")
        var payload = task.payload
        var digest = task.digest
        // Check the server first. Finalization may have succeeded before a crash,
        // even after the file has been organized or deleted on another device.
        if (payload != null) {
            checkpoint(ImportPhase.STATUS)
            val status = api.status(task.id)
            if (status?.optString("state") == "committed") {
                store.finish(task, "uploaded", digest)
                return true
            }
            if (payload.optString("keyId") == keyId && status?.optBoolean("uploaded") == true) {
                checkpoint(ImportPhase.FINALIZE)
                api.commit(task.id)
                store.finish(task, "uploaded", digest)
                return true
            }
        }
        if (payload == null || payload.optString("keyId") != keyId || !stage.isFile ||
            stage.length() != payload.getLong("bytes")) {
            checkpoint(ImportPhase.SOURCE)
            val before = provider.stat(task.uri) ?: throw ImportFailure("missing")
            if (before.size != task.size || before.modified != task.modified) throw ImportFailure("source_changed")
            if (before.size < 0) throw ImportFailure("unknown_size")
            if (before.size !in 1..MAX_IMPORT_BYTES) throw ImportFailure("file_size")
            val resolver = applicationContext.contentResolver
            val metadata = JSONObject().put("label", before.name.take(160))
                .put("filename", before.name.take(255)).put("size", before.size)
            val types = ImportStore.types(store.preferences())
            val result = try {
                val input = resolver.openInputStream(task.uri) ?: throw ImportFailure("unavailable", true)
                input.use {
                    checkpoint(ImportPhase.ENCRYPT)
                    ImportCipher.encrypt(it, stage, owner, task.id, keyId, decoded(credential.getString("publicKey")),
                        before.size, metadata, check) { bytes, length ->
                        val type = detectedType(bytes, length) ?: throw ImportFailure("filtered")
                        if (type !in types) throw ImportFailure("filtered")
                        metadata.put("mime", if (type == "pdf") "application/pdf" else "image/$type")
                        if (type != "pdf") {
                            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                            BitmapFactory.decodeByteArray(bytes, 0, length, bounds)
                            if (bounds.outWidth > 0 && bounds.outHeight > 0) {
                                metadata.put("width", bounds.outWidth).put("height", bounds.outHeight)
                            }
                        }
                    }
                }
            } catch (error: Exception) {
                stage.delete()
                throw error
            }
            checkpoint(ImportPhase.SOURCE)
            val after = provider.stat(task.uri)
            if (after?.size != before.size || after.modified != before.modified) {
                stage.delete()
                throw ImportFailure("source_changed")
            }
            digest = LocalImportSecrets.fingerprint(result.digest)
            if (!task.allowDuplicate && store.knows(digest)) {
                store.finish(task, "duplicate")
                return false
            }
            payload = result.payload
            store.saveStage(task, digest, payload)
        }
        checkpoint(ImportPhase.RESERVE)
        if (api.reserve(payload).optString("state") != "committed") {
            checkpoint(ImportPhase.STATUS)
            val existing = api.status(task.id)
            if (existing?.optBoolean("uploaded") != true) {
                checkpoint(ImportPhase.SEND)
                api.upload(task.id, stage)
            }
            checkpoint(ImportPhase.FINALIZE)
            api.commit(task.id)
        }
        store.finish(task, "uploaded", digest)
        return true
    }

    private fun handleFailure(store: ImportStore, task: ImportTask, failure: ImportFailure) {
        val retry = if (failure.retryable && task.attempts < 8) {
            val delay = 30_000L * (1L shl task.attempts.coerceAtMost(7))
            System.currentTimeMillis() + delay + Random.nextLong(delay / 4)
        } else null
        store.fail(task, failure.code, retry)
    }

    private fun notify(count: Int) {
        val context = applicationContext
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val channel = "kagaz_imports"
        manager.createNotificationChannel(NotificationChannel(channel, "Automatic imports", NotificationManager.IMPORTANCE_LOW))
        val launch = Intent(context, MainActivity::class.java).putExtra(ImportChannel.NOTIFICATION_LAUNCH, true)
        val tap = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        manager.notify(504, Notification.Builder(context, channel)
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentTitle("Kagaz")
            .setContentText(if (count == 1) "1 new file securely imported" else "$count new files securely imported")
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true).setContentIntent(tap).build())
    }
}

private class ImportHttp(origin: String, private val token: String, private val check: () -> Unit) {
    private val base = URI(origin).also {
        require(it.scheme == "https" && it.host != null && it.userInfo == null &&
            it.query == null && it.fragment == null && (it.path.isEmpty() || it.path == "/"))
    }

    fun status(id: String): JSONObject? = try {
        request("GET", "/$id")
    } catch (error: ImportFailure) {
        if (error.code == "not_found" || error.code == "reservation_expired") null else throw error
    }

    fun reserve(payload: JSONObject): JSONObject = request("POST", "", payload)
    fun upload(id: String, file: File) { request("PUT", "/$id/upload", file = file) }
    fun commit(id: String) { request("POST", "/$id/commit", JSONObject()) }

    private fun request(method: String, suffix: String, json: JSONObject? = null, file: File? = null): JSONObject {
        check()
        val connection = base.resolve("/v1/imports/uploads$suffix").toURL().openConnection() as HttpsURLConnection
        ImportWork.request.set(connection)
        try {
            check()
            connection.requestMethod = method
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            connection.setRequestProperty("Authorization", "Import $token")
            connection.setRequestProperty("Cache-Control", "no-store")
            if (json != null) {
                val bytes = json.toString().toByteArray()
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { it.write(bytes) }
            }
            if (file != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/octet-stream")
                connection.setFixedLengthStreamingMode(file.length())
                connection.outputStream.use { out ->
                    file.inputStream().use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            check()
                            val read = input.read(buffer)
                            if (read < 0) break
                            out.write(buffer, 0, read)
                        }
                    }
                }
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader()?.use { reader ->
                val contents = CharArray(8192)
                var offset = 0
                while (offset < contents.size) {
                    val read = reader.read(contents, offset, contents.size - offset)
                    if (read < 0) break
                    offset += read
                }
                String(contents, 0, offset)
            }
            if (code in 200..299) return JSONObject(text ?: "{}")
            val reason = runCatching { JSONObject(text ?: "{}").optJSONObject("error")?.optString("code") }.getOrNull()
            throw when {
                code == 401 -> ImportFailure("auth", httpStatus = code)
                code == 404 -> ImportFailure("not_found", httpStatus = code)
                code == 410 -> ImportFailure("reservation_expired", true, httpStatus = code)
                code == 429 || code >= 500 -> ImportFailure("server", true, httpStatus = code)
                reason == "quota_exceeded" -> ImportFailure("quota", httpStatus = code)
                reason == "reservation_conflict" -> ImportFailure("reservation", true, httpStatus = code)
                reason == "object_missing" -> ImportFailure("unavailable", true, diagnostic = "object_missing", httpStatus = code)
                reason == "invalid_length" || reason == "object_size_mismatch" ->
                    ImportFailure("upload", diagnostic = reason, httpStatus = code)
                else -> ImportFailure("upload", httpStatus = code)
            }
        } catch (error: IOException) {
            check()
            throw ImportFailure("network", true, diagnostic = ImportDiagnostics.exception(error))
        } finally {
            ImportWork.request.compareAndSet(connection, null)
            connection.disconnect()
        }
    }
}
