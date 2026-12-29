package com.karlshare.karlshare

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * KarlShare's own APK, for Quick Share to read. Straight from where Android keeps
 * it, so nothing is copied first. It has this one file and cannot be written to.
 */
class SelfProvider : ContentProvider() {
    private fun apk(uri: Uri): File {
        if (uri.path != "/$NAME") throw FileNotFoundException(uri.toString())
        return File(context!!.applicationInfo.sourceDir)
    }

    override fun onCreate() = true

    override fun getType(uri: Uri) = APK

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        args: Array<out String>?,
        order: String?,
    ): Cursor {
        val size = apk(uri).length()
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(columns, 1).apply {
            addRow(
                columns.map {
                    when (it) {
                        OpenableColumns.DISPLAY_NAME -> NAME
                        OpenableColumns.SIZE -> size
                        "mime_type" -> APK
                        else -> null
                    }
                },
            )
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("read only")
        return ParcelFileDescriptor.open(apk(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, args: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<out String>?) = 0

    companion object {
        const val APK = "application/vnd.android.package-archive"
        private const val NAME = "KarlShare.apk"

        fun uri(context: Context): Uri = Uri.parse("content://${context.packageName}.self/$NAME")
    }
}
