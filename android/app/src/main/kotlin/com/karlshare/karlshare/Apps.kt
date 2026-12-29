package com.karlshare.karlshare

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import java.io.ByteArrayOutputStream
import java.io.File

/** Installed apps, as files to send; and installing the ones that arrive. */
class Apps(private val context: Context) {
    private val packages = context.packageManager

    fun list(): List<Map<String, Any?>> {
        val launchable = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return packages.queryIntentActivities(launchable, 0)
            .map { it.activityInfo.applicationInfo }
            .distinctBy { it.packageName }
            .filter {
                val system = it.flags and ApplicationInfo.FLAG_SYSTEM != 0
                val updated = it.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP != 0
                (!system || updated) && it.packageName != context.packageName
            }
            .map { app ->
                // Apps from the Play Store are often several APKs, and the first
                // one alone does not install.
                val apks = listOf(app.sourceDir) + app.splitSourceDirs.orEmpty()
                mapOf(
                    "id" to app.packageName,
                    "name" to app.loadLabel(packages).toString(),
                    "apks" to apks,
                    "size" to apks.sumOf { File(it).length() },
                )
            }
            .sortedBy { (it["name"] as String).lowercase() }
    }

    /**
     * KarlShare as it is installed here, to be given to another phone. Null when
     * it came in pieces made for this phone, which would not run on another.
     */
    fun self(): Map<String, Any?>? {
        val own = context.applicationInfo
        if (!own.splitSourceDirs.isNullOrEmpty()) return null
        val apk = File(own.sourceDir)
        return mapOf(
            "path" to apk.path,
            "size" to apk.length(),
            "modified" to apk.lastModified(),
            "quick" to (quickShare() != null),
        )
    }

    private fun handOver() = Intent(Intent.ACTION_SEND).setType(SelfProvider.APK)

    /** Quick Share on this phone: Samsung's own, or the one Google brings. */
    private fun quickShare(): ComponentName? {
        val takers = packages.queryIntentActivities(handOver(), 0).map { it.activityInfo }.filter { it.exported }
        val quick = takers.find { it.packageName == SAMSUNG }
            ?: takers.find { it.packageName == GOOGLE && it.name.contains("nearby", ignoreCase = true) }
        return quick?.let { ComponentName(it.packageName, it.name) }
    }

    /**
     * Opens Quick Share with KarlShare in it. It connects the two phones by
     * itself, with no network, and the person picks the other one there.
     */
    fun giveAway(from: Context): Boolean {
        val quick = quickShare() ?: return false
        val apk = SelfProvider.uri(context)
        // It may go on reading after its own screen has closed.
        context.grantUriPermission(quick.packageName, apk, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        from.startActivity(
            handOver().setComponent(quick)
                .putExtra(Intent.EXTRA_STREAM, apk)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .apply {
                    clipData = ClipData.newRawUri("KarlShare", apk)
                    if (from !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                },
        )
        return true
    }

    fun icon(id: String): ByteArray {
        val size = 144
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        packages.getApplicationIcon(id).apply {
            setBounds(0, 0, size, size)
            draw(Canvas(bitmap))
        }
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }

    /**
     * Hands one app, as one or several APKs, to Android's installer, which asks
     * the person. Returns false when they must first allow it in settings.
     */
    fun install(apks: List<String>): Boolean {
        if (Build.VERSION.SDK_INT >= 26 && !packages.canRequestPackageInstalls()) {
            context.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return false
        }
        val installer = packages.packageInstaller
        val id = installer.createSession(
            PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL),
        )
        installer.openSession(id).use { session ->
            for (path in apks) {
                val file = File(path)
                session.openWrite(file.name, 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out, 1 shl 20) }
                    session.fsync(out)
                }
            }
            val action = "${context.packageName}.INSTALLED.$id"
            ContextCompat.registerReceiver(
                context,
                object : BroadcastReceiver() {
                    override fun onReceive(c: Context, status: Intent) {
                        val code = status.getIntExtra(PackageInstaller.EXTRA_STATUS, -999)
                        if (code == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                            @Suppress("DEPRECATION")
                            status.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                ?.let(c::startActivity)
                        } else {
                            c.unregisterReceiver(this)
                        }
                    }
                },
                IntentFilter(action),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            // The installer fills in the result, so the intent must be mutable.
            val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val answer = PendingIntent.getBroadcast(
                context, id, Intent(action).setPackage(context.packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or mutable,
            )
            session.commit(answer.intentSender)
        }
        return true
    }

    private companion object {
        const val SAMSUNG = "com.samsung.android.app.sharelive"
        const val GOOGLE = "com.google.android.gms"
    }
}
