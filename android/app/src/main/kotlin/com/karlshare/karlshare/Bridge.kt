package com.karlshare.karlshare

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Everything Dart asks Android for. The engine itself is Dart; this is only
 * what a phone will not let Dart do by itself.
 */
@SuppressLint("StaticFieldLeak") // Holds the application context, which never leaks.
object Bridge : MethodChannel.MethodCallHandler {
    private const val TAG = "KarlShare"

    private lateinit var app: Context
    private lateinit var channel: MethodChannel
    private var flutter: FlutterEngine? = null
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newFixedThreadPool(4)

    lateinit var files: Files private set
    private lateinit var wifi: Wifi
    private lateinit var apps: Apps
    private var multicast: WifiManager.MulticastLock? = null

    /** The window, when there is one. */
    var activity: MainActivity? = null

    /** Something shared or opened before Dart was listening. */
    private var waiting: Map<String, Any?>? = null

    fun engine(context: Context): FlutterEngine {
        flutter?.let { return it }
        app = context.applicationContext
        files = Files(app)
        wifi = Wifi(app, ::emit)
        apps = Apps(app)
        val engine = FlutterEngine(app)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "karlshare/android")
        channel.setMethodCallHandler(this)
        flutter = engine
        return engine
    }

    fun emit(event: String, value: Any?) = main.post { channel.invokeMethod(event, value) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                wifi.watch()
                result.success(
                    mapOf(
                        "sdk" to Build.VERSION.SDK_INT,
                        "model" to deviceName(),
                        "waiting" to waiting,
                    ),
                )
                waiting = null
            }
            "saveFolder" -> background(result) {
                val downloads = Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_DOWNLOADS,
                )
                File(downloads, "KarlShare").path
            }
            "multicast" -> {
                multicast(call.arguments as Boolean)
                result.success(null)
            }

            "working" -> {
                TransferService.show(app, call.arguments as Map<*, *>)
                result.success(null)
            }
            "idle" -> {
                TransferService.hide(app)
                result.success(null)
            }
            "ask" -> {
                TransferService.ask(app, call.arguments as Map<*, *>)
                result.success(null)
            }
            "unask" -> {
                TransferService.unask(app)
                result.success(null)
            }

            "host" -> wifi.host(call.argument<Boolean>("fast") ?: true) { reply(result, it) }
            "unhost" -> {
                wifi.unhost()
                result.success(null)
            }
            "join" -> wifi.join(
                call.argument<String>("ssid")!!,
                call.argument<String>("password")!!,
            ) { reply(result, it) }
            "leave" -> {
                wifi.leave()
                result.success(null)
            }
            "wifi" -> result.success(wifi.state())
            "settings" -> {
                openSettings(call.arguments as String)
                result.success(null)
            }

            "pickFiles" -> files.pick(activity, folder = false) { reply(result, it) }
            "pickFolder" -> files.pick(activity, folder = true) { reply(result, it) }
            "describe" -> background(result) {
                files.describe(call.arguments<List<String>>()!!.map(Uri::parse))
            }
            "openFd" -> background(result) { files.open(Uri.parse(call.arguments as String)) }
            "small" -> background(result) { files.small(Uri.parse(call.arguments as String)) }
            "scan" -> {
                files.scan(call.arguments<List<String>>()!!)
                result.success(null)
            }

            "apps" -> background(result) { apps.list() }
            "appIcon" -> background(result) { apps.icon(call.arguments as String) }
            "self" -> background(result) { apps.self() }
            "giveAway" -> background(result) { apps.giveAway(activity ?: app) }
            "install" -> background(result) { apps.install(call.arguments<List<String>>()!!) }
            else -> result.notImplemented()
        }
    }

    private fun reply(result: MethodChannel.Result, value: Any?) = main.post { result.success(value) }

    /** Off the main thread, so that the screen never waits for a disk. */
    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        work.execute {
            try {
                reply(result, block())
            } catch (e: Exception) {
                Log.w(TAG, "native call failed", e)
                main.post { result.error(e.javaClass.simpleName, e.message, null) }
            }
        }
    }

    fun later(block: () -> Unit) = work.execute(block)

    // ---- share sheet and karlshare:// links ---------------------------------

    fun received(intent: Intent?) {
        intent ?: return
        val message: Map<String, Any?> = when (intent.action) {
            Intent.ACTION_VIEW -> mapOf("link" to (intent.dataString ?: return))
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                val uris = sharedUris(intent)
                if (uris.isEmpty()) return
                uris.forEach { files.keep(it, intent.flags) }
                mapOf("uris" to uris.map(Uri::toString))
            }
            TransferService.OPEN -> mapOf("open" to intent.getStringExtra("id"))
            else -> return
        }
        // Dart takes it with "start" if it is not listening yet.
        waiting = message
        main.post {
            channel.invokeMethod("received", message, object : MethodChannel.Result {
                override fun success(result: Any?) { waiting = null }
                override fun error(code: String, message: String?, details: Any?) {}
                override fun notImplemented() {}
            })
        }
    }

    private fun sharedUris(intent: Intent): List<Uri> {
        val clip = intent.clipData
        if (clip != null) return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        @Suppress("DEPRECATION")
        return if (intent.action == Intent.ACTION_SEND) {
            listOfNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM))
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        }
    }

    // ---- small things -------------------------------------------------------

    /** Without this lock Android drops broadcast packets to save power. */
    private fun multicast(on: Boolean) {
        val lock = multicast ?: (app.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createMulticastLock("karlshare:discovery")
            .apply { setReferenceCounted(false) }
            .also { multicast = it }
        if (on) lock.acquire() else if (lock.isHeld) lock.release()
    }

    /** What the owner calls this phone, else its model. */
    private fun deviceName(): String {
        val named = Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME)
        if (!named.isNullOrBlank()) return named
        val maker = Build.MANUFACTURER.replaceFirstChar(Char::uppercase)
        return if (Build.MODEL.startsWith(maker, ignoreCase = true)) Build.MODEL else "$maker ${Build.MODEL}"
    }

    private fun openSettings(which: String) {
        if (which == "wifi" && wifi.turnOn()) return
        val action = when (which) {
            "wifi" -> if (Build.VERSION.SDK_INT >= 29) Settings.Panel.ACTION_WIFI else Settings.ACTION_WIFI_SETTINGS
            "location" -> Settings.ACTION_LOCATION_SOURCE_SETTINGS
            else -> Settings.ACTION_APPLICATION_DETAILS_SETTINGS
        }
        val intent = Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (which == "app") intent.data = Uri.fromParts("package", app.packageName, null)
        try {
            app.startActivity(intent)
        } catch (e: Exception) {
            Log.w(TAG, "no settings screen for $which", e)
        }
    }
}
