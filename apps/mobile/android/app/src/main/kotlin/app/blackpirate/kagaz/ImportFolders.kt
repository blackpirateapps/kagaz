package app.blackpirate.kagaz

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.util.ArrayDeque

internal data class SourceDocument(
    val uri: Uri,
    val name: String,
    val size: Long,
    val modified: Long,
    val mime: String,
    val nested: Boolean = false,
)

internal class ImportFolders(private val resolver: ContentResolver) {
    fun take(uri: Uri) {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT && DocumentsContract.isTreeUri(uri))
        resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    fun has(uri: Uri): Boolean = resolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission }

    fun release(uri: Uri) {
        if (has(uri)) resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    fun rootName(tree: Uri): String {
        val id = DocumentsContract.getTreeDocumentId(tree)
        return stat(DocumentsContract.buildDocumentUriUsingTree(tree, id))?.name
            ?: throw ImportFailure("permission")
    }

    fun stat(uri: Uri): SourceDocument? = resolver.query(uri, columns, null, null, null)?.use { cursor ->
        if (!cursor.moveToFirst()) null
        else SourceDocument(uri, cursor.getString(1) ?: "Imported file",
            if (cursor.isNull(3)) -1 else cursor.getLong(3), cursor.getLong(4), cursor.getString(2) ?: "")
    }

    fun scan(tree: Uri, recursive: Boolean, checkActive: () -> Unit, visit: (SourceDocument) -> Unit) {
        if (!has(tree)) throw ImportFailure("permission")
        val pending = ArrayDeque<String>()
        val root = DocumentsContract.getTreeDocumentId(tree)
        pending.add(root)
        val seen = mutableSetOf<String>()
        while (pending.isNotEmpty()) {
            checkActive()
            val parent = pending.removeFirst()
            if (!seen.add(parent)) continue
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent)
            val entries = resolver.query(children, columns, null, null, null) ?: throw ImportFailure("permission")
            entries.use { cursor ->
                while (cursor.moveToNext()) {
                    checkActive()
                    val id = cursor.getString(0) ?: continue
                    val name = cursor.getString(1) ?: "Imported file"
                    val mime = cursor.getString(2) ?: ""
                    if (mime == Document.MIME_TYPE_DIR) {
                        if (recursive) pending.add(id)
                    } else if (cursor.getInt(5) and Document.FLAG_VIRTUAL_DOCUMENT == 0 && !temporary(name)) {
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
                        visit(SourceDocument(uri, name, if (cursor.isNull(3)) -1 else cursor.getLong(3),
                            cursor.getLong(4), mime, nested = parent != root))
                    }
                }
            }
        }
    }

    companion object {
        private val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS)
    }
}

internal fun temporary(name: String): Boolean =
    name.startsWith('.') || name.lowercase().let { it.endsWith(".part") || it.endsWith(".crdownload") ||
        it.endsWith(".tmp") || it.endsWith(".download") || it.endsWith(".partial") }

internal fun typeHint(file: SourceDocument): String? = when {
    file.mime == "application/pdf" || file.name.endsWith(".pdf", true) -> "pdf"
    file.mime == "image/jpeg" || file.name.endsWith(".jpg", true) || file.name.endsWith(".jpeg", true) -> "jpeg"
    file.mime == "image/png" || file.name.endsWith(".png", true) -> "png"
    else -> null
}

internal fun detectedType(bytes: ByteArray, length: Int): String? = when {
    length >= 5 && bytes.copyOf(5).contentEquals("%PDF-".toByteArray()) -> "pdf"
    length >= 3 && bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte() && bytes[2] == 0xff.toByte() -> "jpeg"
    length >= 8 && bytes.copyOf(8).contentEquals(byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 13, 10, 26, 10)) -> "png"
    else -> null
}
