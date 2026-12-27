package com.karlshare.karlshare

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Runs while files are moving. It does no work itself: it tells Android that
 * the work going on in this process matters, so that the processor, the Wi-Fi
 * and the process stay on with the screen off or the app closed.
 */
class TransferService : Service() {
    private var processor: PowerManager.WakeLock? = null
    private var radio: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            PAUSE, RESUME, CANCEL -> Bridge.emit("action", mapOf("do" to intent.action, "id" to latest["id"]))
        }
        try {
            // Android stops the app if this does not follow within seconds.
            ServiceCompat.startForeground(
                this, WORKING, notification(this),
                if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE else 0,
            )
        } catch (e: Exception) {
            // Started from the background, where Android 12+ says no. The
            // transfer goes on for as long as Android lets the process live.
            Log.w("KarlShare", "no foreground service", e)
            stopSelf()
            return START_NOT_STICKY
        }
        started = true
        hold()
        if (stopping) stopSelf()
        return START_NOT_STICKY
    }

    @SuppressLint("WakelockTimeout") // Ends with the service, whatever happens.
    private fun hold() {
        if (processor == null) {
            processor = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "karlshare:transfer")
                .apply { setReferenceCounted(false) }
        }
        if (radio == null) {
            // The newer mode only works with the screen on, and this one still
            // keeps the radio from sleeping on every version.
            @Suppress("DEPRECATION")
            radio = (applicationContext.getSystemService(WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "karlshare:transfer")
                .apply { setReferenceCounted(false) }
        }
        processor?.acquire()
        radio?.acquire()
    }

    override fun onDestroy() {
        processor?.let { if (it.isHeld) it.release() }
        radio?.let { if (it.isHeld) it.release() }
        running = false
        started = false
        super.onDestroy()
    }

    companion object {
        const val OPEN = "com.karlshare.OPEN"
        private const val PAUSE = "pause"
        private const val RESUME = "resume"
        private const val CANCEL = "cancel"
        private const val WORKING = 1
        private const val ASKING = 2
        private const val QUIET = "transfers"
        private const val LOUD = "requests"

        private var latest: Map<*, *> = emptyMap<String, Any>()
        /** Android was asked to start it. */
        private var running = false

        /** It did, and the notification is up. */
        private var started = false
        private var stopping = false

        fun show(context: Context, state: Map<*, *>) {
            latest = state
            stopping = false
            channels(context)
            if (running) {
                manager(context).notify(WORKING, notification(context))
                return
            }
            try {
                ContextCompat.startForegroundService(context, Intent(context, TransferService::class.java))
                running = true
            } catch (e: IllegalStateException) {
                Log.w("KarlShare", "cannot start from the background", e)
            }
        }

        fun hide(context: Context) {
            // A service that was asked to start must first show its notification,
            // or Android calls it a crash. Until then it stops itself.
            stopping = true
            if (started) context.stopService(Intent(context, TransferService::class.java))
        }

        /** Someone wants to send something and the app is not on screen. */
        fun ask(context: Context, state: Map<*, *>) {
            channels(context)
            val n = NotificationCompat.Builder(context, LOUD)
                .setSmallIcon(R.drawable.ic_stat_karlshare)
                .setContentTitle(state["title"] as String)
                .setContentText(state["text"] as String)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(open(context, state["id"] as String?))
                .build()
            manager(context).notify(ASKING, n)
        }

        fun unask(context: Context) = manager(context).cancel(ASKING)

        private fun manager(context: Context) =
            context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager

        private fun channels(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            manager(context).createNotificationChannels(
                listOf(
                    NotificationChannel(QUIET, "Transfers", NotificationManager.IMPORTANCE_LOW),
                    NotificationChannel(LOUD, "Requests to send you files", NotificationManager.IMPORTANCE_HIGH),
                ),
            )
        }

        private fun open(context: Context, id: String?): PendingIntent = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).setAction(OPEN).putExtra("id", id)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun action(context: Context, name: String): PendingIntent = PendingIntent.getService(
            context, name.hashCode(), Intent(context, TransferService::class.java).setAction(name),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun notification(context: Context): Notification {
            val percent = latest["percent"] as Int? ?: -1
            val paused = latest["paused"] == true
            return NotificationCompat.Builder(context, QUIET)
                .setSmallIcon(R.drawable.ic_stat_karlshare)
                .setContentTitle(latest["title"] as String? ?: "KarlShare")
                .setContentText(latest["text"] as String?)
                .setProgress(100, percent.coerceAtLeast(0), percent < 0)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setContentIntent(open(context, latest["id"] as String?))
                .addAction(
                    0, if (paused) "Resume" else "Pause",
                    action(context, if (paused) RESUME else PAUSE),
                )
                .addAction(0, "Cancel", action(context, CANCEL))
                .build()
        }
    }
}
