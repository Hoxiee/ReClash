package com.rainclash.plugins

import android.app.Activity
import android.app.AppOpsManager
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import com.rainclash.common.Components
import com.rainclash.common.PendingCallback
import com.rainclash.common.VpnTakeover
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

class DoctorPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware,
    EventChannel.StreamHandler {

    private lateinit var context: Context

    private lateinit var methodChannel: MethodChannel

    private lateinit var eventChannel: EventChannel

    private var activityBinding: ActivityPluginBinding? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    private val pendingVpn = PendingCallback<Boolean>()

    private val pendingSettings = PendingCallback<Boolean>()

    private var events: EventChannel.EventSink? = null

    private var lastPublished: Map<String, Any?>? = null

    private val connectivityManager: ConnectivityManager
        get() = context.getSystemService(ConnectivityManager::class.java)

    private val activityResultListener =
        PluginRegistry.ActivityResultListener { requestCode, resultCode, _ ->
            when (requestCode) {
                REQUEST_VPN -> {
                    val granted = resultCode == Activity.RESULT_OK
                    if (granted) {
                        rememberGranted()
                    }
                    pendingVpn.resolve(granted)
                    publish()
                    true
                }

                REQUEST_SETTINGS -> {
                    pendingSettings.resolve(true)
                    publish()
                    true
                }

                else -> false
            }
        }

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = publishLater()

        override fun onLost(network: Network) = publishLater()

        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) =
            publishLater()

        override fun onLinkPropertiesChanged(
            network: Network,
            linkProperties: LinkProperties,
        ) = publishLater()
    }

    private val lifecycleCallbacks = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityResumed(activity: Activity) = publish()

        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}

        override fun onActivityStarted(activity: Activity) {}

        override fun onActivityPaused(activity: Activity) {}

        override fun onActivityStopped(activity: Activity) {}

        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}

        override fun onActivityDestroyed(activity: Activity) {}
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, "${Components.PACKAGE_NAME}/doctor")
        methodChannel.setMethodCallHandler(this)
        eventChannel = EventChannel(
            binding.binaryMessenger,
            "${Components.PACKAGE_NAME}/doctor/state",
        )
        eventChannel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        onCancel(null)
        resolveAll()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestVpnPermission" -> requestVpnPermission {
                result.success(it)
                publish()
            }

            "openSettings" -> {
                val action = when (call.arguments as? String) {
                    "vpn" -> Settings.ACTION_VPN_SETTINGS
                    "privateDns" -> Settings.ACTION_WIRELESS_SETTINGS
                    "dateTime" -> Settings.ACTION_DATE_SETTINGS
                    "captivePortal" -> Settings.ACTION_WIFI_SETTINGS
                    else -> {
                        result.error("invalidTarget", "Unknown settings target", call.arguments)
                        return
                    }
                }
                openSettings(action) {
                    result.success(it)
                    publish()
                }
            }

            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        events = sink
        lastPublished = null
        publish()
        // Device facts describe the network under the tunnel, so a Wi-Fi to
        // mobile handover has to republish them; the request used to filter
        // for VPN networks, which no handover touches.
        connectivityManager.registerNetworkCallback(
            NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                .build(),
            networkCallback,
        )
        connectivityManager.registerNetworkCallback(
            NetworkRequest.Builder()
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                .build(),
            networkCallback,
        )
        (context.applicationContext as Application)
            .registerActivityLifecycleCallbacks(lifecycleCallbacks)
    }

    override fun onCancel(arguments: Any?) {
        events ?: return
        events = null
        lastPublished = null
        try {
            connectivityManager.unregisterNetworkCallback(networkCallback)
        } catch (_: IllegalArgumentException) {
        }
        (context.applicationContext as Application)
            .unregisterActivityLifecycleCallbacks(lifecycleCallbacks)
    }

    private fun publishLater() {
        mainHandler.post { publish() }
    }

    private fun publish() {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            publishLater()
            return
        }
        val sink = events ?: return
        val state = readState()
        if (state == lastPublished) {
            return
        }
        lastPublished = state
        sink.success(state)
    }

    private fun resolveAll() {
        pendingVpn.resolve(false)
        pendingSettings.resolve(false)
    }

    private fun requestVpnPermission(callback: (Boolean) -> Unit) {
        val intent = VpnService.prepare(context)
        if (intent == null) {
            rememberGranted()
            callback(true)
            return
        }
        val activity = activityBinding?.activity
        if (activity == null) {
            callback(false)
            return
        }
        pendingVpn.replace(callback, supersededValue = false)
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_VPN)
        } catch (_: ActivityNotFoundException) {
            pendingVpn.resolve(false)
        }
    }

    private fun openSettings(action: String, callback: (Boolean) -> Unit) {
        val activity = activityBinding?.activity
        if (activity == null) {
            callback(false)
            return
        }
        pendingSettings.replace(callback, supersededValue = false)
        val started = listOf(action, Settings.ACTION_SETTINGS).any {
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(Intent(it), REQUEST_SETTINGS)
                true
            } catch (_: ActivityNotFoundException) {
                false
            }
        }
        if (!started) {
            pendingSettings.resolve(false)
        }
    }

    private val prefs
        get() = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun rememberGranted() {
        prefs.edit().putBoolean(KEY_VPN_GRANTED, true).apply()
    }

    // Never VpnService.prepare here: for an app the user once allowed, it silently moves the
    // system VPN slot to the caller and revokes whichever tunnel holds it, so a passive read
    // from a background build kills the running VPN of another app on every network change.
    private fun vpnPermission(): String {
        val remembered = prefs.getBoolean(KEY_VPN_GRANTED, false)
        return when (vpnConsent()) {
            true -> {
                rememberGranted()
                "granted"
            }
            false -> if (remembered) "revoked" else "notAsked"
            null -> if (remembered) "granted" else "notAsked"
        }
    }

    /** The consent the system checks before it lets this app take the slot; null when unreadable. */
    private fun vpnConsent(): Boolean? = try {
        val ops = context.getSystemService(AppOpsManager::class.java)
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ops.unsafeCheckOpNoThrow(OP_ACTIVATE_VPN, Process.myUid(), context.packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(OP_ACTIVATE_VPN, Process.myUid(), context.packageName)
        }
        mode == AppOpsManager.MODE_ALLOWED
    } catch (_: IllegalArgumentException) {
        null
    } catch (_: SecurityException) {
        null
    }

    /**
     * The apps that may have taken the slot after the system revoked this app's tunnel: the
     * owner of a VPN that is up now, else every other app that ships a VPN service.
     */
    @Suppress("DEPRECATION")
    private fun vpnLostTo(networks: List<Pair<Network, NetworkCapabilities>>): List<String> {
        if (!VpnTakeover.revoked) return emptyList()
        val vpnOwners = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            networks.filter { (_, caps) -> caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) }
                .map { (_, caps) -> caps.ownerUid }
        } else {
            emptyList()
        }
        if (Process.myUid() in vpnOwners) return emptyList()
        val packageManager = context.packageManager
        val owners = vpnOwners.flatMap { uid ->
            packageManager.getPackagesForUid(uid)?.toList().orEmpty()
        }
        val candidates = owners.ifEmpty {
            packageManager.queryIntentServices(Intent(VpnService.SERVICE_INTERFACE), 0)
                .map { it.serviceInfo.packageName }
        }
        val ownLabel = context.applicationInfo.loadLabel(packageManager).toString()
        return candidates.distinct()
            .filter { it != context.packageName }
            .map { name ->
                val label = runCatching {
                    packageManager.getApplicationLabel(
                        packageManager.getApplicationInfo(name, 0),
                    ).toString()
                }.getOrDefault(name)
                if (label == ownLabel) "$label ($name)" else label
            }
            .sorted()
    }

    private fun readState(): Map<String, Any?> {
        val manager = connectivityManager
        val networks = manager.allNetworks.mapNotNull { network ->
            manager.getNetworkCapabilities(network)?.let { network to it }
        }
        val otherVpn = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && networks.any { (_, caps) ->
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                caps.ownerUid != Process.myUid()
        }
        val underlying = underlyingNetwork(manager, networks)
        val dns = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            underlying?.let { manager.getLinkProperties(it) }
        } else {
            null
        }
        val host = dns?.privateDnsServerName
        val portal = networks.firstOrNull { it.first == underlying }?.second
        return mapOf(
            "vpnPermission" to vpnPermission(),
            "otherVpn" to otherVpn,
            "vpnLostTo" to vpnLostTo(networks),
            "alwaysOnVpnApp" to alwaysOnVpnApp(),
            "killSwitch" to killSwitch(),
            "packageName" to context.packageName,
            "privateDns" to when {
                dns == null -> null
                host != null -> "strict"
                dns.isPrivateDnsActive -> "opportunistic"
                else -> "off"
            },
            "privateDnsHost" to host,
            // Mobile carriers run a billing portal on data with no balance;
            // the system notification owns that sign-in, so only Wi-Fi raises
            // the prompt this app can act on.
            "captivePortal" to (
                portal?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true &&
                    portal.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL)
                ),
        )
    }

    private fun underlyingNetwork(
        manager: ConnectivityManager,
        networks: List<Pair<Network, NetworkCapabilities>>,
    ): Network? {
        val active = manager.activeNetwork
        val activeCaps = networks.firstOrNull { it.first == active }?.second
        if (active != null && activeCaps != null &&
            !activeCaps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        ) {
            return active
        }
        return networks
            .filter { (_, caps) ->
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            }
            .sortedByDescending {
                it.second.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            }
            .firstOrNull()?.first
    }

    private fun alwaysOnVpnApp(): String? = try {
        Settings.Secure.getString(context.contentResolver, "always_on_vpn_app") ?: ""
    } catch (_: Exception) {
        null
    }

    private fun killSwitch(): String? = try {
        val resolver = context.contentResolver
        if (Settings.Secure.getString(resolver, "always_on_vpn_app") != context.packageName) {
            "off"
        } else if (Settings.Secure.getInt(resolver, "always_on_vpn_lockdown", 0) == 1) {
            "on"
        } else {
            "alwaysOn"
        }
    } catch (_: Exception) {
        null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addActivityResultListener(activityResultListener)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachFromActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachFromActivity()
        resolveAll()
    }

    private fun detachFromActivity() {
        activityBinding?.removeActivityResultListener(activityResultListener)
        activityBinding = null
    }

    private companion object {
        // Every plugin on the activity sees every result; BatteryPlugin holds 1005.
        const val REQUEST_VPN = 1006

        const val REQUEST_SETTINGS = 1007

        const val PREFS = "doctor"

        const val KEY_VPN_GRANTED = "doctor.vpnGranted"

        // AppOpsManager.OPSTR_ACTIVATE_VPN is hidden; the string itself is public in the op table.
        const val OP_ACTIVATE_VPN = "android:activate_vpn"
    }
}
