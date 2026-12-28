package com.karlshare.karlshare

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.util.Log
import android.util.Size
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream

/** Choosing files with Android's own picker, and reading what it returns. */
class Files(private val context: Context) {
    private val resolver = context.contentResolver
    private var pending: ((List<Map<String, Any?>>) -> Unit)? = null

    fun pick(activity: Activity?, folder: Boolean, done: (List<Map<String, Any?>>) -> Unit) {
        if (activity == null || pending != null) return done(emptyList())
        val intent = if (folder) {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("*/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        intent.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        pending = done
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, if (folder) PICK_FOLDER else PICK_FILES)
        } catch (e: Exception) {
            Log.w("KarlShare", "no file picker", e)
            finish(emptyList())
        }
    }

    private fun finish(items: List<Map<String, Any?>>) {
        pending?.invoke(items)
        pending = null
    }

    fun onResult(request: Int, result: Int, data: Intent?): Boolean {
        if (request != PICK_FILES && request != PICK_FOLDER) return false
        if (result != Activity.RESULT_OK || data == null) {
            finish(emptyList())
            return true
        }
        Bridge.later {
            val items = try {
                if (request == PICK_FOLDER) {
                    keep(data.data!!, data.flags)
                    walk(data.data!!)
                } else {
                    val clip = data.clipData
                    val uris = if (clip != null) {
                        (0 until clip.itemCount).map { clip.getItemAt(it).uri }
                    } else {
                        listOfNotNull(data.data)
                    }
                    uris.forEach { keep(it, data.flags) }
                    describe(uris)
                }
            } catch (e: Exception) {
                Log.w("KarlShare", "could not read the selection", e)
                emptyList()
            }
            finish(items)
        }
        return true
    }

    /** Keeps read access after a restart, so an interrupted transfer can continue. */
    fun keep(uri: Uri, flags: Int) {
        if (flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION == 0) return
        try {
            resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
            // Offered for this visit only.
        }
    }

    fun describe(uris: List<Uri>): List<Map<String, Any?>> = uris.map { uri ->
        var name: String? = null
        var size = -1L
        var modified = 0L
        try {
            resolver.query(uri, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    c.getColumnIndex(OpenableColumns.DISPLAY_NAME).let { if (it >= 0) name = c.getString(it) }
                    c.getColumnIndex(OpenableColumns.SIZE).let { if (it >= 0 && !c.isNull(it)) size = c.getLong(it) }
                    c.getColumnIndex(Document.COLUMN_LAST_MODIFIED)
                        .let { if (it >= 0 && !c.isNull(it)) modified = c.getLong(it) }
                }
            }
        } catch (e: Exception) {
            Log.w("KarlShare", "no details for a shared file", e)
        }
        // Some apps give no size, or a wrong one. The descriptor knows.
        val real = try {
            resolver.openFileDescriptor(uri, "r")?.use { if (seekable(it)) it.statSize else copy(uri).length() }
        } catch (_: Exception) {
            null
        }
        item(uri, name ?: uri.lastPathSegment ?: "file", real ?: size, modified)
    }

    private fun item(uri: Uri, name: String, size: Long, modified: Long) =
        mapOf("uri" to uri.toString(), "name" to name, "size" to size, "modified" to modified)

    /** Lists a whole folder with one query per level, without opening files. */
    private fun walk(tree: Uri): List<Map<String, Any?>> {
        val items = mutableListOf<Map<String, Any?>>()
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        val rootName = resolver.query(
            DocumentsContract.buildDocumentUriUsingTree(tree, rootId),
            arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null,
        )?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Folder"
        val left = ArrayDeque(listOf(rootId to rootName))
        while (left.isNotEmpty()) {
            val (id, path) = left.removeFirst()
            resolver.query(
                DocumentsContract.buildChildDocumentsUriUsingTree(tree, id),
                arrayOf(
                    Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
                    Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED,
                ),
                null, null, null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val name = "$path/${c.getString(1)}"
                    if (c.getString(2) == Document.MIME_TYPE_DIR) {
                        left.addLast(c.getString(0) to name)
                    } else {
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0))
                        items += item(uri, name, if (c.isNull(3)) -1 else c.getLong(3), c.getLong(4))
                    }
                }
            }
        }
        return items
    }

    /** A descriptor Dart now owns and closes. */
    fun open(uri: Uri): Int {
        val pfd = resolver.openFileDescriptor(uri, "r") ?: throw java.io.FileNotFoundException()
        if (seekable(pfd)) return pfd.detachFd()
        pfd.close()
        return ParcelFileDescriptor.open(copy(uri), ParcelFileDescriptor.MODE_READ_ONLY).detachFd()
    }

    /** Files that come from the cloud can be a pipe, which cannot be resumed. */
    private fun seekable(pfd: ParcelFileDescriptor) = try {
        Os.lseek(pfd.fileDescriptor, 0, OsConstants.SEEK_CUR)
        true
    } catch (_: ErrnoException) {
        false
    }

    private fun copy(uri: Uri): File {
        val file = File(context.cacheDir, "shared/${uri.toString().hashCode().toUInt()}")
        if (file.exists()) return file
        file.parentFile!!.mkdirs()
        val part = File("${file.path}.part")
        resolver.openInputStream(uri)!!.use { from -> FileOutputStream(part).use { from.copyTo(it, 1 shl 20) } }
        part.renameTo(file)
        return file
    }

    /** A small JPEG of a picture, or null when Android cannot draw it. */
    fun small(uri: Uri): ByteArray? {
        val made = try {
            if (Build.VERSION.SDK_INT >= 29) resolver.loadThumbnail(uri, Size(SMALL, SMALL), null) else null
        } catch (_: Exception) {
            null // Not every app that shares a photo has a small one of it.
        }
        val bitmap = made ?: drawn(uri) ?: return null
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 82, out)
        bitmap.recycle()
        return out.toByteArray()
    }

    private fun drawn(uri: Uri): Bitmap? {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, o) }
        if (o.outWidth <= 0) return null
        o.inJustDecodeBounds = false
        o.inSampleSize = maxOf(1, minOf(o.outWidth, o.outHeight) / SMALL)
        val flat = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, o) } ?: return null
        val turn = try {
            resolver.openInputStream(uri)?.use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
            } ?: 0f
        } catch (_: Exception) {
            0f
        }
        if (turn == 0f) return flat
        return Bitmap.createBitmap(flat, 0, 0, flat.width, flat.height, Matrix().apply { postRotate(turn) }, true)
    }

    /** Makes received photos and videos show up in the gallery. */
    fun scan(paths: List<String>) =
        MediaScannerConnection.scanFile(context, paths.toTypedArray(), null, null)

    private companion object {
        const val SMALL = 320
        const val PICK_FILES = 7101
        const val PICK_FOLDER = 7102
    }
}
