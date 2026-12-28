package com.karlshare.karlshare

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pGroup
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import java.net.Inet4Address
import java.net.NetworkInterface
import java.security.SecureRandom

/** Making a Wi-Fi network with no router, joining one, and noticing changes. */
@SuppressLint("MissingPermission") // Dart asks for permission before calling.
class Wifi(private val context: Context, private val emit: (String, Any?) -> Unit) {
    private val wifi = context.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val networks = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())

    private val direct = context.getSystemService(Context.WIFI_P2P_SERVICE) as WifiP2pManager?
    private val channel by lazy { direct?.initialize(context, Looper.getMainLooper(), null) }
    private var group = false
    private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null
    private val hosting get() = group || hotspot != null

    private var router: Network? = null
    private var joined: Network? = null
    private var joining: ConnectivityManager.NetworkCallback? = null

    fun state(): Map<String, Any?> = mapOf(
        "wifi" to wifi.isWifiEnabled,
        "location" to LocationManagerCompat.isLocationEnabled(
            context.getSystemService(Context.LOCATION_SERVICE) as LocationManager,
        ),
        "connected" to (router != null || joined != null || sharing()),
        "hotspot" to sharing(),
    )

    /**
     * The person's own hotspot is on. Android tells apps nothing about it, but it
     * has a network adapter with an address. Turning Wi-Fi on would end it, and
     * nearby devices are already reached through it.
     */
    private fun sharing(): Boolean {
        if (hosting) return false
        val known = listOfNotNull(router, joined)
            .mapNotNull { networks.getLinkProperties(it)?.interfaceName }
        return adapters().any { it.name !in known && ACCESS_POINT.containsMatchIn(it.name) }
    }

    /** Turns Wi-Fi on, which only Android 9 and older let an app do. */
    @Suppress("DEPRECATION")
    fun turnOn() = Build.VERSION.SDK_INT < 29 && wifi.setWifiEnabled(true)

    // ---- the network we are on ----------------------------------------------

    private var watching = false
    private var wasOn = wifi.isWifiEnabled
    private var switchedOn = -2500L

    fun watch() {
        if (watching) return
        watching = true
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        networks.registerNetworkCallback(request, object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = changed(network)
            override fun onLinkPropertiesChanged(network: Network, link: LinkProperties) = changed(network)
            override fun onLost(network: Network) {
                main.post {
                    if (router == network) router = null
                    route()
                    emit("network", null)
                }
            }

            private fun changed(network: Network) {
                main.post {
                    if (network != joined) router = network
                    route()
                    emit("network", null)
                }
            }
        })
        val switches = IntentFilter(WifiManager.WIFI_STATE_CHANGED_ACTION).apply {
            addAction(LocationManager.MODE_CHANGED_ACTION)
            addAction(HOTSPOT_CHANGED)
        }
        ContextCompat.registerReceiver(context, object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                val on = wifi.isWifiEnabled
                if (on && !wasOn) switchedOn = SystemClock.elapsedRealtime()
                wasOn = on
                emit("switches", null)
                // The hotspot gets its address a moment after it says it is on.
                if (intent.action == HOTSPOT_CHANGED) {
                    main.postDelayed({ emit("network", null) }, 1000)
                }
            }
        }, switches, ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    /**
     * On a Wi-Fi without internet Android sends everything through mobile data,
     * where nearby devices cannot be reached. This app only ever talks to nearby
     * devices, so it always uses Wi-Fi. While hosting, Android's own rules for
     * the hotspot are the right ones.
     */
    private fun route() {
        networks.bindProcessToNetwork(if (hosting) null else joined ?: router)
    }

    // ---- hosting ------------------------------------------------------------

    /**
     * A Wi-Fi Direct group first: Android lets us ask for 5 GHz there, which is
     * several times faster than the ordinary hotspot, and any device can join it
     * like normal Wi-Fi.
     */
    fun host(fast: Boolean, done: (Map<String, Any?>) -> Unit) {
        unhost()
        // Wi-Fi Direct starts a little after the Wi-Fi it belongs to.
        val wait = switchedOn + 2500 - SystemClock.elapsedRealtime()
        if (wait > 0) main.postDelayed({ start(fast, done) }, wait) else start(fast, done)
    }

    private fun start(fast: Boolean, done: (Map<String, Any?>) -> Unit) {
        val hasDirect = channel != null && wifi.isWifiEnabled &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT)
        if (!hasDirect) return hotspot(done)
        val make = {
            if (Build.VERSION.SDK_INT >= 29) {
                val bands = if (fast) {
                    listOf(WifiP2pConfig.GROUP_OWNER_BAND_5GHZ, WifiP2pConfig.GROUP_OWNER_BAND_AUTO)
                } else {
                    listOf(WifiP2pConfig.GROUP_OWNER_BAND_2GHZ, WifiP2pConfig.GROUP_OWNER_BAND_AUTO)
                }
                group(bands, done)
            } else {
                direct!!.createGroup(
                    channel,
                    created({ describe(20, done) }, { unlessKept(done) { hotspot(done) } }),
                )
            }
        }
        // A group left over from before would make this fail. Next to a hotspot
        // there is none, and Android could ask its question for this already.
        if (sharing()) make() else direct!!.removeGroup(channel, answered(make))
    }

    /**
     * While the person's own hotspot is on, Android asks them whether it may go,
     * and asks again for every further try. If it is still on after a try, the
     * answer was no, and that is the end of it.
     */
    private fun unlessKept(done: (Map<String, Any?>) -> Unit, next: () -> Unit) {
        if (!sharing()) return next()
        // After a yes, the hotspot takes a moment to go.
        main.postDelayed({ if (sharing()) done(mapOf("problem" to "refused")) else next() }, 800)
    }

    @RequiresApi(29)
    private fun group(bands: List<Int>, done: (Map<String, Any?>) -> Unit) {
        val band = bands.firstOrNull() ?: return hotspot(done)
        val config = WifiP2pConfig.Builder()
            // The first two letters after DIRECT- are required by the standard.
            .setNetworkName("DIRECT-ks-KarlShare-${secret(4)}")
            .setPassphrase(secret(10))
            .setGroupOperatingBand(band)
            .build()
        direct!!.createGroup(
            channel!!, config,
            created({ describe(20, done) }, { unlessKept(done) { group(bands.drop(1), done) } }),
        )
    }

    /** The group takes a moment to come up after Android says yes. */
    private fun describe(tries: Int, done: (Map<String, Any?>) -> Unit) {
        direct!!.requestGroupInfo(channel) { info: WifiP2pGroup? ->
            val ip = info?.`interface`?.let(::addressOf)
            if (info != null && info.isGroupOwner && info.passphrase != null && ip != null) {
                group = true
                route()
                val mhz = if (Build.VERSION.SDK_INT >= 29) info.frequency else 0
                done(network(info.networkName, info.passphrase, ip, mhz))
            } else if (tries > 0) {
                main.postDelayed({ describe(tries - 1, done) }, 250)
            } else {
                direct.removeGroup(channel, null)
                unlessKept(done) { hotspot(done) }
            }
        }
    }

    private fun hotspot(done: (Map<String, Any?>) -> Unit) {
        if (Build.VERSION.SDK_INT < 26) return done(mapOf("problem" to "unsupported"))
        val before = addresses()
        try {
            wifi.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                    hotspot = reservation
                    route()
                    address(before, 20) { ip -> done(describe(reservation, ip)) }
                }

                override fun onStopped() {
                    hotspot = null
                    route()
                    emit("unhosted", null)
                }

                override fun onFailed(reason: Int) = done(
                    mapOf(
                        "problem" to when {
                            reason == ERROR_TETHERING_DISALLOWED -> "disallowed"
                            sharing() -> "refused"
                            else -> "busy"
                        },
                    ),
                )
            }, main)
        } catch (e: SecurityException) {
            done(mapOf("problem" to if (state()["location"] == false) "location" else "permission"))
        } catch (e: IllegalStateException) {
            Log.w("KarlShare", "hotspot", e)
            done(mapOf("problem" to "busy"))
        }
    }

    @RequiresApi(26)
    private fun describe(r: WifiManager.LocalOnlyHotspotReservation, ip: String?): Map<String, Any?> {
        if (Build.VERSION.SDK_INT >= 30) {
            val c = r.softApConfiguration
            @Suppress("DEPRECATION")
            return network(c.ssid ?: "", c.passphrase ?: "", ip, 0)
        }
        @Suppress("DEPRECATION")
        val c: WifiConfiguration? = r.wifiConfiguration
        @Suppress("DEPRECATION")
        return network(c?.SSID?.trim('"') ?: "", c?.preSharedKey?.trim('"') ?: "", ip, 0)
    }

    private fun network(name: String, password: String, ip: String?, mhz: Int) =
        mapOf("ssid" to name, "password" to password, "ip" to ip, "mhz" to mhz)

    /** The hotspot's address is the one that was not there before it started. */
    private fun address(before: Set<String>, tries: Int, done: (String?) -> Unit) {
        val new = (addresses() - before).firstOrNull()
        if (new != null || tries == 0) return done(new)
        main.postDelayed({ address(before, tries - 1, done) }, 150)
    }

    /** The network adapters in use, without the ones for mobile data. */
    private fun adapters(): Sequence<NetworkInterface> =
        (NetworkInterface.getNetworkInterfaces() ?: return emptySequence()).asSequence()
            .filter { it.isUp && !it.isLoopback && !it.name.startsWith("rmnet") && !it.name.startsWith("ccmni") }
            .filter { a -> a.inetAddresses.asSequence().any { it is Inet4Address } }

    private fun addresses(): Set<String> = adapters()
        .flatMap { it.inetAddresses.asSequence() }
        .filterIsInstance<Inet4Address>()
        .mapNotNull { it.hostAddress }
        .toSet()

    private fun addressOf(name: String): String? = NetworkInterface.getByName(name)
        ?.inetAddresses?.asSequence()?.filterIsInstance<Inet4Address>()?.firstOrNull()?.hostAddress

    fun unhost() {
        if (group) direct?.removeGroup(channel, null)
        group = false
        if (Build.VERSION.SDK_INT >= 26) hotspot?.close()
        hotspot = null
        route()
    }

    private fun created(yes: () -> Unit, no: () -> Unit) = object : WifiP2pManager.ActionListener {
        override fun onSuccess() = yes()
        override fun onFailure(reason: Int) {
            Log.i("KarlShare", "Wi-Fi Direct group refused: $reason")
            no()
        }
    }

    private fun answered(next: () -> Unit) = created(next, next)

    /** No letters or digits that look alike, because people may type it. */
    private fun secret(length: Int): String {
        val letters = "abcdefghjkmnpqrstuvwxyz23456789"
        val random = SecureRandom()
        return (1..length).map { letters[random.nextInt(letters.length)] }.joinToString("")
    }

    // ---- joining ------------------------------------------------------------

    /** Android shows its own question first, then connects just this app. */
    fun join(ssid: String, password: String, done: (Boolean) -> Unit) {
        leave()
        if (Build.VERSION.SDK_INT < 29) return joinOld(ssid, password, done)
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(
                WifiNetworkSpecifier.Builder().setSsid(ssid).setWpa2Passphrase(password).build(),
            )
            .build()
        var answered = false
        fun answer(ok: Boolean) {
            if (!answered) done(ok)
            answered = true
        }
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                joined = network
                route()
                answer(true)
            }

            override fun onUnavailable() {
                joining = null
                answer(false)
            }

            override fun onLost(network: Network) {
                joined = null
                route()
                emit("left", null)
            }
        }
        joining = callback
        networks.requestNetwork(request, callback, main, 60_000)
    }

    @Suppress("DEPRECATION")
    private fun joinOld(ssid: String, password: String, done: (Boolean) -> Unit) {
        if (!wifi.isWifiEnabled) wifi.isWifiEnabled = true
        val id = wifi.addNetwork(
            WifiConfiguration().apply {
                SSID = "\"$ssid\""
                preSharedKey = "\"$password\""
            },
        )
        if (id < 0 || !wifi.enableNetwork(id, true)) return done(false)
        fun check(tries: Int) {
            when {
                wifi.connectionInfo?.ssid == "\"$ssid\"" && wifi.connectionInfo.ipAddress != 0 -> done(true)
                tries == 0 -> done(false)
                else -> main.postDelayed({ check(tries - 1) }, 500)
            }
        }
        check(40)
    }

    fun leave() {
        joining?.let(networks::unregisterNetworkCallback)
        joining = null
        joined = null
        route()
    }

    private companion object {
        /** Sent by Android, though it has no name in the public SDK. */
        const val HOTSPOT_CHANGED = "android.net.wifi.WIFI_AP_STATE_CHANGED"

        /** What makers call the adapter of a hotspot. */
        val ACCESS_POINT = Regex("^(swlan|ap\\d|ap_br|softap|wifi_ap|wlan)")
    }
}
