package app.blackpirate.kagaz

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal data class WatchedTree(val id: String, val uri: Uri, val name: String,
    val paused: Boolean, val denied: Boolean)

internal data class ImportTask(val id: String, val folder: String, val uri: Uri,
    val size: Long, val modified: Long, val state: String, val firstSeen: Long,
    val digest: String?, val payload: JSONObject?, val attempts: Int, val allowDuplicate: Boolean)

internal class ImportStore(context: Context) : SQLiteOpenHelper(context, "auto-import.db", null, 1) {
    private val storage = File(context.noBackupFilesDir, "auto-import").apply { mkdirs() }
    val db: SQLiteDatabase get() = writableDatabase

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE config (name TEXT PRIMARY KEY, value TEXT NOT NULL)")
        db.execSQL("""CREATE TABLE folders (id TEXT PRIMARY KEY, tree TEXT NOT NULL, name TEXT NOT NULL,
            paused INTEGER NOT NULL DEFAULT 0, denied INTEGER NOT NULL DEFAULT 0)""")
        db.execSQL("""CREATE TABLE queue (id TEXT PRIMARY KEY, folder TEXT NOT NULL, source TEXT NOT NULL,
            uri TEXT NOT NULL, size INTEGER NOT NULL, modified INTEGER NOT NULL, seen INTEGER NOT NULL,
            state TEXT NOT NULL, digest TEXT, payload TEXT, attempts INTEGER NOT NULL DEFAULT 0,
            nested INTEGER NOT NULL DEFAULT 0, allow_duplicate INTEGER NOT NULL DEFAULT 0,
            retry_at INTEGER NOT NULL DEFAULT 0, error TEXT)""")
        db.execSQL("CREATE UNIQUE INDEX queue_source ON queue(folder,source,size,modified)")
        db.execSQL("CREATE INDEX queue_pending ON queue(state,retry_at,seen)")
        db.execSQL("CREATE INDEX queue_digest ON queue(digest,state)")
        db.execSQL("CREATE TABLE history (digest TEXT PRIMARY KEY)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) =
        error("Unsupported Auto Import database version")

    fun <T> transaction(operation: () -> T): T {
        db.beginTransaction()
        return try {
            operation().also { db.setTransactionSuccessful() }
        } finally {
            db.endTransaction()
        }
    }

    fun get(name: String): String? = db.rawQuery("SELECT value FROM config WHERE name=?", arrayOf(name))
        .use { if (it.moveToFirst()) it.getString(0) else null }

    fun set(name: String, value: String) = db.execSQL("INSERT OR REPLACE INTO config VALUES (?,?)", arrayOf(name, value))
    fun delete(name: String) = db.execSQL("DELETE FROM config WHERE name=?", arrayOf(name))
    fun preferences(): JSONObject = JSONObject(get("settings") ?: "{}")
    fun credential(): JSONObject? = get("credential")?.let { JSONObject(LocalImportSecrets.open("credential:${get("account")}", it)) }

    fun credentialReady(value: JSONObject? = credential()): Boolean =
        get("authRequired") != "true" && (value?.optLong("expiresAt") ?: 0) > System.currentTimeMillis() / 1000

    fun credential(value: JSONObject) {
        set("credential", LocalImportSecrets.seal("credential:${get("account")}", value.toString()))
    }

    fun folderList(): List<WatchedTree> = db.rawQuery("SELECT * FROM folders ORDER BY rowid", null).use { rows ->
        buildList {
            while (rows.moveToNext()) {
                val id = rows.getString(0)
                add(WatchedTree(id, Uri.parse(LocalImportSecrets.open("tree:$id", rows.getString(1))),
                    LocalImportSecrets.open("name:$id", rows.getString(2)), rows.getInt(3) == 1, rows.getInt(4) == 1))
            }
        }
    }

    fun addFolder(folder: WatchedTree) = db.execSQL("INSERT INTO folders VALUES (?,?,?,?,?)",
        arrayOf<Any?>(folder.id, LocalImportSecrets.seal("tree:${folder.id}", folder.uri.toString()),
            LocalImportSecrets.seal("name:${folder.id}", folder.name), if (folder.paused) 1 else 0, 0))

    fun observe(folder: WatchedTree, document: SourceDocument, state: String, seen: Long, reimport: Boolean = false) {
        val opaque = LocalImportSecrets.fingerprint(document.uri.toString().toByteArray())
        val match = "folder=? AND source=? AND size=? AND modified=?"
        val args = arrayOf(folder.id, opaque, document.size.toString(), document.modified.toString())
        val previous = db.rawQuery("SELECT state FROM queue WHERE $match", args)
            .use { if (it.moveToFirst()) it.getString(0) else null }
        if (reimport) {
            if (previous !in listOf("uploaded", "duplicate")) return
            db.delete("queue", match, args)
        } else if (previous == "missing" && state == "waiting") {
            db.delete("queue", match, args)
        } else if (previous != null) return
        val id = randomId()
        val values = ContentValues().apply {
            put("id", id)
            put("folder", folder.id)
            put("source", opaque)
            put("uri", LocalImportSecrets.seal("source:$id", document.uri.toString()))
            put("size", document.size)
            put("modified", document.modified)
            put("seen", seen)
            put("state", state)
            put("nested", if (document.nested) 1 else 0)
            put("allow_duplicate", if (reimport) 1 else 0)
        }
        db.insertWithOnConflict("queue", null, values, SQLiteDatabase.CONFLICT_IGNORE)
    }

    fun eligible(now: Long, limit: Int): List<ImportTask> = db.rawQuery("""SELECT q.id,q.folder,q.uri,q.size,q.modified,
        q.state,q.seen,q.digest,q.payload,q.attempts,q.allow_duplicate $activeQueue
        AND q.seen<=? AND q.retry_at<=? ORDER BY q.seen LIMIT ?""",
        arrayOf(recursionFlag(), (now - STABILITY_MILLIS).toString(), now.toString(), limit.toString())).use { rows ->
        buildList { while (rows.moveToNext()) add(task(rows)) }
    }

    private fun task(rows: Cursor): ImportTask {
        val id = rows.getString(0)
        return ImportTask(id, rows.getString(1), Uri.parse(LocalImportSecrets.open("source:$id", rows.getString(2))),
            rows.getLong(3), rows.getLong(4), rows.getString(5), rows.getLong(6), rows.getString(7),
            rows.getString(8)?.let(::JSONObject), rows.getInt(9), rows.getInt(10) == 1)
    }

    fun staged(id: String) = File(storage, "$id.bin")
    fun saveStage(task: ImportTask, digest: String, payload: JSONObject) = db.execSQL(
        "UPDATE queue SET state='encrypted',digest=?,payload=?,error=NULL WHERE id=?",
        arrayOf(digest, payload.toString(), task.id))

    fun knows(digest: String): Boolean = db.rawQuery("SELECT 1 FROM history WHERE digest=?", arrayOf(digest))
        .use { it.moveToFirst() }

    fun finish(task: ImportTask, state: String, digest: String? = null) {
        transaction {
            if (state == "uploaded" && digest != null) {
                db.execSQL("INSERT OR IGNORE INTO history VALUES (?)", arrayOf(digest))
                set("lastUpload", System.currentTimeMillis().toString())
            }
            db.execSQL("UPDATE queue SET state=?,payload=NULL,digest=NULL,error=NULL WHERE id=?", arrayOf(state, task.id))
        }
        staged(task.id).delete()
    }

    fun fail(task: ImportTask, code: String, retryAt: Long?) {
        db.execSQL("UPDATE queue SET state=?,attempts=attempts+1,error=?,retry_at=? WHERE id=?",
            arrayOf<Any?>(if (retryAt == null) "failed" else "retry", code, retryAt ?: 0, task.id))
        if (retryAt == null) {
            db.execSQL("UPDATE queue SET payload=NULL,digest=NULL WHERE id=?", arrayOf(task.id))
            staged(task.id).delete()
        }
    }

    fun cleanup() {
        val stages = db.rawQuery("SELECT id FROM queue WHERE payload IS NOT NULL", null).use { rows ->
            buildSet { while (rows.moveToNext()) add("${rows.getString(0)}.bin") }
        }
        storage.listFiles()?.filter { it.name !in stages }?.forEach { it.delete() }
    }

    fun remove(folder: WatchedTree) {
        transaction {
            db.execSQL("DELETE FROM queue WHERE folder=?", arrayOf(folder.id))
            db.execSQL("DELETE FROM folders WHERE id=?", arrayOf(folder.id))
        }
        cleanup()
    }

    fun pause(id: String, paused: Boolean) =
        db.execSQL("UPDATE folders SET paused=? WHERE id=?", arrayOf<Any?>(if (paused) 1 else 0, id))

    fun deny(id: String, denied: Boolean) =
        db.execSQL("UPDATE folders SET denied=? WHERE id=?", arrayOf<Any?>(if (denied) 1 else 0, id))

    private fun recursionFlag() = if (preferences().optBoolean("recursive", true)) "1" else "0"

    private val activeQueue = """FROM queue q JOIN folders f ON f.id=q.folder
        WHERE f.paused=0 AND f.denied=0 AND (q.nested=0 OR CAST(? AS INTEGER)=1)
        AND q.state IN ('waiting','encrypted','retry')"""

    fun nextUploadAt(): Long? = db.rawQuery("""SELECT MIN(MAX(q.seen + $STABILITY_MILLIS, q.retry_at))
        $activeQueue""", arrayOf(recursionFlag())).use { row ->
        if (row.moveToFirst() && !row.isNull(0)) row.getLong(0) else null
    }

    fun queueExisting(folder: WatchedTree, seen: Long): Int {
        val values = ContentValues().apply {
            put("state", "waiting")
            put("seen", seen)
            put("attempts", 0)
            put("retry_at", 0)
        }
        return db.update("queue", values,
            "folder=? AND state='baseline' AND (nested=0 OR CAST(? AS INTEGER)=1)",
            arrayOf(folder.id, recursionFlag()))
    }

    private fun excludedByFolder(): Map<String, Int> = db.rawQuery("""SELECT folder, COUNT(*) FROM queue
        WHERE state='baseline' AND (nested=0 OR CAST(? AS INTEGER)=1) GROUP BY folder""",
        arrayOf(recursionFlag())).use { rows ->
        buildMap { while (rows.moveToNext()) put(rows.getString(0), rows.getInt(1)) }
    }

    fun count(states: String): Int = db.rawQuery("SELECT COUNT(*) FROM queue WHERE state IN ($states)", null)
        .use { it.moveToFirst(); it.getInt(0) }

    fun status(context: Context): Map<String, Any?> {
        val prefs = preferences()
        val folders = folderList()
        val excluded = excludedByFolder()
        val pending = count("'waiting','encrypted','retry'")
        val failed = count("'failed'")
        val enabled = prefs.optBoolean("enabled")
        val manual = ImportWork.manualPending(context)
        val current = get("activity")
        val ready = credentialReady()
        val activity = when {
            (enabled || manual) && current in listOf("scanning", "uploading") -> current
            folders.any { it.denied } -> "permission"
            current == "scan_failed" || current == "upload_unavailable" -> current
            (enabled || get("authRequired") == "true") && !ready -> "auth"
            (enabled || manual) && pending > 0 && !ImportWork.connected(context, false) -> "network"
            (enabled || manual) && pending > 0 && prefs.optBoolean("wifi", true) && !ImportWork.connected(context, true) -> "wifi"
            failed > 0 && (pending == 0 || !manual) -> "failed"
            !enabled && !manual -> "paused"
            pending > 0 -> "pending"
            manual -> "queued"
            else -> "idle"
        }
        return mapOf(
            "enabled" to enabled,
            "credentialReady" to ready,
            "manualSyncPending" to manual,
            "wifi" to prefs.optBoolean("wifi", true),
            "recursive" to prefs.optBoolean("recursive", true),
            "existing" to prefs.optBoolean("existing"),
            "notifications" to prefs.optBoolean("notifications"),
            "minutes" to prefs.optInt("minutes", 15),
            "pending" to pending, "failed" to failed, "activity" to activity,
            "failureReason" to db.rawQuery("SELECT error FROM queue WHERE state='failed' ORDER BY seen DESC LIMIT 1", null)
                .use { if (it.moveToFirst()) it.getString(0) else null },
            "lastScan" to get("lastScan")?.toLongOrNull(),
            "lastUpload" to get("lastUpload")?.toLongOrNull(),
            "scanSucceeded" to (get("scanSucceeded") == "true"),
            "types" to types(prefs).toList(),
            "folders" to folders.map { mapOf("id" to it.id, "name" to it.name,
                "paused" to it.paused, "permissionLost" to it.denied, "excluded" to (excluded[it.id] ?: 0)) },
        )
    }

    fun checkpoint(phase: ImportPhase) = set("diagnostic_phase", phase.name)

    fun recordImportEvent(phase: ImportPhase, code: String, httpStatus: Int? = null) = transaction {
        set("diagnostic_events", ImportDiagnostics.append(get("diagnostic_events"), phase, code,
            httpStatus, System.currentTimeMillis()))
    }

    fun queueCounts(): Map<String, Int> = db.rawQuery("SELECT state, COUNT(*) FROM queue GROUP BY state", null).use { rows ->
        buildMap { while (rows.moveToNext()) put(rows.getString(0), rows.getInt(1)) }
    }

    fun readyUploadCount(now: Long): Int = db.rawQuery("""SELECT COUNT(*) $activeQueue
        AND q.seen<=? AND q.retry_at<=?""",
        arrayOf(recursionFlag(), (now - STABILITY_MILLIS).toString(), now.toString())).use { row ->
        row.moveToFirst()
        row.getInt(0)
    }

    fun reset() {
        transaction {
            db.execSQL("DELETE FROM queue")
            db.execSQL("DELETE FROM history")
            db.execSQL("DELETE FROM folders")
            db.execSQL("DELETE FROM config")
        }
        cleanup()
    }

    companion object {
        const val STABILITY_MILLIS = 30_000L
        fun types(prefs: JSONObject): Set<String> {
            val types = prefs.optJSONArray("types") ?: JSONArray(listOf("pdf", "jpeg", "png"))
            return (0 until types.length()).map(types::getString).toSet()
        }
    }
}

internal object LocalImportSecrets {
    private val keyStore by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }
    private val encryption by lazy {
        key("kagaz.import.store", KeyProperties.KEY_ALGORITHM_AES,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT) {
            setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
        }
    }
    private val fingerprintKey by lazy {
        key("kagaz.import.fingerprint", KeyProperties.KEY_ALGORITHM_HMAC_SHA256, KeyProperties.PURPOSE_SIGN) {
            setDigests(KeyProperties.DIGEST_SHA256)
        }
    }

    private fun key(alias: String, algorithm: String, purposes: Int,
        options: KeyGenParameterSpec.Builder.() -> Unit): SecretKey =
        (keyStore.getKey(alias, null) as? SecretKey) ?: KeyGenerator.getInstance(algorithm, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, purposes).apply(options).build())
            generateKey()
        }

    fun seal(context: String, value: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, encryption)
        cipher.updateAAD(context.toByteArray())
        return encoded(cipher.iv + cipher.doFinal(value.toByteArray()))
    }

    fun open(context: String, value: String): String {
        val bytes = decoded(value)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, encryption, GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD(context.toByteArray())
        return cipher.doFinal(bytes, 12, bytes.size - 12).toString(Charsets.UTF_8)
    }

    fun fingerprint(bytes: ByteArray): String = encoded(Mac.getInstance("HmacSHA256").run {
        init(fingerprintKey)
        doFinal(bytes)
    })
}
