package com.rainclash.plugins

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import androidx.core.app.NotificationManagerCompat
import com.rainclash.ensureSubscriptionChannel
import com.rainclash.isChannelEnabled
import com.rainclash.showNotice
import com.rainclash.SUBSCRIPTION_NOTICE_CHANNEL
import com.rainclash.common.ensureNotificationChannel
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.ContextCompat.getSystemService
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.core.net.toUri
import androidx.core.view.OnApplyWindowInsetsListener
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.rainclash.R
import com.rainclash.updates.InvalidUpdateApkException
import com.rainclash.updates.UpdateInstaller
import com.rainclash.updates.UpdateInstallStatus
import com.rainclash.common.Components
import com.rainclash.common.GlobalState
import com.rainclash.common.PendingCallback
import com.rainclash.common.QuickAction
import com.rainclash.common.quickIntent
import com.rainclash.common.registerReceiverCompat
import com.rainclash.common.shortcutId
import com.rainclash.getPackageIconPath
import com.rainclash.packages.PackageResolver
import com.rainclash.showToast
import com.google.gson.Gson
import java.io.File
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class AppPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {

    private var activity: Activity? = null

    private var activityBinding: ActivityPluginBinding? = null

    private val activityResultListener =
        PluginRegistry.ActivityResultListener(::onActivityResult)

    private val permissionsResultListener =
        PluginRegistry.RequestPermissionsResultListener(::onRequestPermissionsResultListener)

    private lateinit var channel: MethodChannel

    private lateinit var scope: CoroutineScope

    private val vpnPrepareCallback = PendingCallback<Boolean>()

    private val requestNotificationCallback = PendingCallback<Boolean>()

    private val notificationSettingsCallback = PendingCallback<Boolean>()

    private val requestInstalledAppsCallback = PendingCallback<Boolean>()

    private val requestLocalNetworkCallback = PendingCallback<Boolean>()

    private var isRequestingNotificationPermission = false

    private var isRequestingLocalNetworkPermission = false

    private var skipLocalNetworkPermissionRequest = false

    private val gson = Gson()

    private val packageResolver by lazy {
        PackageResolver(
            GlobalState.application.packageManager,
            GlobalState.application.packageName,
        )
    }

    private var packageChangeContext: Context? = null

    private val packageChangeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null || intent.data?.schemeSpecificPart == GlobalState.application.packageName) {
                return
            }
            val addedByUpdate = intent.action == Intent.ACTION_PACKAGE_ADDED &&
                intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)
            if (addedByUpdate) {
                return
            }
            packageResolver.invalidate()
            channel.invokeMethod("packagesChanged", null)
        }
    }

    private var skipNotificationPermissionRequest = false

    @Suppress("DEPRECATION")
    private val isTelevision by lazy {
        val packageManager = GlobalState.application.packageManager
        packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION) ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    private var floatingIme = false

    // A TV keyboard floats over the app and reports a zero-height IME inset.
    private val imeInsetsListener = OnApplyWindowInsetsListener { view, insets ->
        val ime = WindowInsetsCompat.Type.ime()
        reportFloatingIme(insets.isVisible(ime) && insets.getInsets(ime).bottom == 0)
        ViewCompat.onApplyWindowInsets(view, insets)
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    /**
     * The permission and consent hops below touch the Activity — starting an
     * activity for result, raising a permission prompt — and read the state that
     * tracks whether one is already up. Their callers are coroutines on
     * [Dispatchers.Default], while the answers come back on the main thread
     * through the ActivityAware listeners, so main is the one thread both ends
     * can agree on. A plain main-looper post rather than the plugin scope: the
     * scope is cancelled when the engine detaches, and a request dropped there
     * would leave its caller waiting for a callback that can no longer run.
     */
    private fun onMainThread(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "deviceIdentityStoragePath" -> {
                result.success(File(GlobalState.application.noBackupFilesDir, "subscription-device.json").absolutePath)
            }

            "deviceIdentity" -> {
                val id = Settings.Secure.getString(
                    GlobalState.application.contentResolver,
                    Settings.Secure.ANDROID_ID,
                )
                result.success(
                    mapOf(
                        "id" to id,
                        "osVersion" to Build.VERSION.RELEASE,
                        "model" to listOf(Build.MANUFACTURER, Build.MODEL)
                            .filter { it.isNotBlank() }
                            .distinct()
                            .joinToString(" "),
                    ),
                )
            }

            "getNetworkCost" -> reply(result) {
                val manager = GlobalState.application.getSystemService(ConnectivityManager::class.java)
                val active = manager.activeNetwork
                var network = active
                var capabilities = active?.let(manager::getNetworkCapabilities)
                if (capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) {
                    network = manager.allNetworks.filter { candidate ->
                        manager.getNetworkCapabilities(candidate)?.let {
                            !it.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                                it.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                                it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                        } == true
                    }.singleOrNull()
                    capabilities = network?.let(manager::getNetworkCapabilities)
                }
                mapOf(
                    "connected" to (active != null),
                    "identity" to "${active?.networkHandle}:${network?.networkHandle}",
                    "metered" to capabilities?.let {
                        !it.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                    },
                )
            }

            "moveTaskToBack" -> {
                activity?.moveTaskToBack(true)
                result.success(true)
            }

            "getAppIcon" -> reply(result) {
                LauncherIconAliases.current(enabledAppIcons(GlobalState.application.packageManager))
            }

            "setAppIcon" -> {
                val key = call.arguments as? String
                if (key == null) {
                    result.error("INVALID_ARGUMENT", "App icon must be a string", null)
                } else {
                    requestedAppIcon = LauncherIconAliases.resolve(key)
                    reply(result) {
                        applyAppIcon()
                        true
                    }
                }
            }

            "updateExcludeFromRecents" -> {
                val value = call.argument<Boolean>("value")
                updateExcludeFromRecents(value)
                result.success(true)
            }

            "initShortcuts" -> {
                val labels = shortcutLabels(call.arguments)
                if (labels == null) {
                    result.error(
                        "INVALID_ARGUMENT",
                        "Shortcut labels must map every quick action to a string",
                        null,
                    )
                } else {
                    initShortcuts(labels)
                    result.success(true)
                }
            }

            "getPackages" -> reply(result) {
                gson.toJson(packageResolver.installedPackages)
            }

            "getDomesticPackageNames" -> {
                val regionCode = call.argument<String>("regionCode")
                if (regionCode.isNullOrBlank()) {
                    result.error("INVALID_ARGUMENT", "Region code is required", null)
                } else {
                    reply(result) {
                        gson.toJson(packageResolver.getDomesticPackageNames(regionCode))
                    }
                }
            }

            "isInstalledAppsPermissionGranted" -> reply(result) {
                packageResolver.hasInstalledAppsPermission()
            }

            "requestInstalledAppsPermission" -> {
                requestInstalledAppsPermission { granted -> result.success(granted) }
            }

            "requestLocalNetworkPermission" -> {
                requestLocalNetworkPermission { granted -> result.success(granted) }
            }

            "getPackageIcon" -> {
                handleGetPackageIcon(call, result)
            }

            "tip" -> {
                val message = call.argument<String>("message")
                GlobalState.application.showToast(message)
                result.success(true)
            }

            "getNotificationStatus" -> reply(result) {
                val context = GlobalState.application
                context.ensureNotificationChannel()
                context.ensureSubscriptionChannel(call.argument<String>("channelName") ?: "Subscription reminders")
                mapOf(
                    "permissionGranted" to NotificationManagerCompat.from(context).areNotificationsEnabled(),
                    "serviceChannelEnabled" to context.isChannelEnabled(GlobalState.NOTIFICATION_CHANNEL),
                    "subscriptionChannelEnabled" to context.isChannelEnabled(SUBSCRIPTION_NOTICE_CHANNEL),
                )
            }

            "openNotificationSettings" -> {
                val context = GlobalState.application
                val channelId = call.argument<String>("channelId")
                val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Intent(if (channelId == null) Settings.ACTION_APP_NOTIFICATION_SETTINGS else Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                        .apply { if (channelId != null) putExtra(Settings.EXTRA_CHANNEL_ID, channelId) }
                } else {
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:".plus(context.packageName).toUri())
                }
                result.success(runCatching {
                    context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    true
                }.getOrDefault(false))
            }

            "requestNotificationsPermission" -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                    ContextCompat.checkSelfPermission(GlobalState.application, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                ) {
                    result.success(NotificationManagerCompat.from(GlobalState.application).areNotificationsEnabled())
                } else if (activity == null) {
                    result.success(false)
                } else {
                    notificationSettingsCallback.replace({ granted -> result.success(granted) }, supersededValue = false)
                    ActivityCompat.requestPermissions(activity!!, arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_SETTINGS_PERMISSION_REQUEST_CODE)
                }
            }

            "showNotice" -> reply(result) {
                GlobalState.application.showNotice(
                    channelName = call.argument<String>("channelName") ?: "Subscription reminders",
                    notificationKey = call.argument<String>("notificationKey") ?: "subscription",
                    title = call.argument<String>("title") ?: "RainClash",
                    message = call.argument<String>("message") ?: "",
                    hideSensitiveOnLockScreen = call.argument<Boolean>("hideSensitiveOnLockScreen") != false,
                    publicMessage = call.argument<String>("publicMessage") ?: "Subscription reminders",
                    actionLabel = call.argument("actionLabel"),
                    actionUrl = call.argument("actionUrl"),
                )
            }

            "openAppSettings" -> {
                result.success(openAppSettings())
            }

            "shareText" -> {
                result.success(shareText(call.argument<String>("text") ?: ""))
            }

            "shareFile" -> {
                result.success(
                    shareFile(
                        call.argument<String>("path") ?: "",
                        call.argument<String>("mimeType") ?: "application/octet-stream",
                        call.argument<String>("text"),
                    ),
                )
            }

            "canRequestPackageInstalls" -> {
                result.success(UpdateInstaller.canRequestInstalls(GlobalState.application))
            }

            "updateInstallBlockedByVpn" -> {
                result.success(UpdateInstaller.blockedByVpn())
            }

            "openUpdateInstallPermission" -> replyUpdate(result) {
                UpdateInstaller.openPermission(activity)
            }

            "updateInstalledVersion" -> replyUpdate(result) {
                val context = GlobalState.application
                context.packageManager.getPackageInfo(context.packageName, 0).versionName
                    ?: throw IllegalStateException("Installed app version is unavailable")
            }

            "updateInstallStatus" -> replyUpdate(result) {
                UpdateInstaller.status(GlobalState.application).wireValue
            }

            "continueUpdateInstall" -> replyUpdate(result) {
                UpdateInstaller.continueInstall(GlobalState.application, activity)
            }

            "verifyUpdateApk", "installApk" -> {
                val path = call.argument<String>("path")
                val version = call.argument<String>("version")
                val sha256 = call.argument<String>("sha256")
                if (path.isNullOrEmpty() || version.isNullOrEmpty() || sha256.isNullOrEmpty()) {
                    result.error("INVALID_ARGUMENT", "APK path, version and SHA-256 are required", null)
                } else {
                    replyUpdate(result) {
                        if (call.method == "verifyUpdateApk") {
                            UpdateInstaller.verify(GlobalState.application, path, version, sha256)
                            null
                        } else {
                            UpdateInstaller.install(
                                GlobalState.application,
                                path,
                                version,
                                sha256,
                                call.argument<Boolean>("automatic") == true,
                            )
                        }
                    }
                }
            }

            "getLastExitInfo" -> reply(result) {
                GlobalState.lastExitInfo()
            }

            else -> {
                result.notImplemented()
            }
        }
    }

    private fun handleGetPackageIcon(call: MethodCall, result: Result) = reply(result) {
        val packageName = call.argument<String>("packageName") ?: ""
        GlobalState.application.packageManager.getPackageIconPath(packageName)
    }

    // A throw inside the plugin scope has no handler and ends the process;
    // the Dart caller gets a PlatformException to handle instead.
    private fun reply(result: Result, block: suspend () -> Any?) {
        scope.launch(Dispatchers.IO) {
            try {
                result.success(block())
            } catch (error: Exception) {
                GlobalState.log("Platform call failed: $error")
                result.error("PLATFORM_ERROR", error.toString(), null)
            }
        }
    }

    @Volatile
    private var requestedAppIcon = LauncherIconAliases.STANDARD

    private val appIconLock = Any()

    private fun appIconComponent(key: String) =
        ComponentName(GlobalState.application.packageName, LauncherIconAliases.className(key))

    private fun enabledAppIcons(manager: PackageManager): Set<String> =
        LauncherIconAliases.keys.filterTo(mutableSetOf()) { key ->
            LauncherIconAliases.isEnabled(key, manager.getComponentEnabledSetting(appIconComponent(key)))
        }

    // Workers may run out of call order, so each applies the latest request.
    private fun applyAppIcon() = synchronized(appIconLock) {
        val manager = GlobalState.application.packageManager
        val change = LauncherIconAliases.change(requestedAppIcon, enabledAppIcons(manager))
            ?: return@synchronized
        val settings = listOfNotNull(
            change.enable?.let { it to PackageManager.COMPONENT_ENABLED_STATE_ENABLED },
        ) + change.disable.map { it to PackageManager.COMPONENT_ENABLED_STATE_DISABLED }
        // Batched, the launcher never draws two entries; earlier APIs enable first.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.setComponentEnabledSettings(
                settings.map { (key, state) ->
                    PackageManager.ComponentEnabledSetting(
                        appIconComponent(key),
                        state,
                        PackageManager.DONT_KILL_APP,
                    )
                },
            )
        } else {
            for ((key, state) in settings) {
                manager.setComponentEnabledSetting(appIconComponent(key), state, PackageManager.DONT_KILL_APP)
            }
        }
    }

    private fun shortcutLabels(arguments: Any?): Map<QuickAction, String>? {
        val map = arguments as? Map<*, *> ?: return null
        return QuickAction.entries.associateWith { action ->
            map[action.shortcutId] as? String ?: return null
        }
    }

    private fun initShortcuts(labels: Map<QuickAction, String>) {
        val shortcuts = SHORTCUT_ORDER.mapIndexed { rank, action ->
            with(ShortcutInfoCompat.Builder(GlobalState.application, action.shortcutId)) {
                setShortLabel(labels.getValue(action))
                setIcon(IconCompat.createWithResource(GlobalState.application, action.shortcutIcon))
                setIntent(action.quickIntent)
                setRank(rank)
                build()
            }
        }
        ShortcutManagerCompat.setDynamicShortcuts(GlobalState.application, shortcuts)
    }

    // Plain circles, not adaptive icons: an adaptive shortcut icon takes the
    // launcher's own mask, which is a square on many devices.
    private val QuickAction.shortcutIcon: Int
        get() = when (this) {
            QuickAction.START -> R.drawable.ic_shortcut_start
            QuickAction.STOP -> R.drawable.ic_shortcut_stop
            QuickAction.TOGGLE -> R.drawable.ic_shortcut_toggle
        }

    private fun replyUpdate(result: Result, block: suspend () -> Any?) {
        scope.launch(Dispatchers.IO) {
            try {
                result.success(block())
            } catch (error: InvalidUpdateApkException) {
                GlobalState.log("Update verification failed: $error")
                result.error("APK_INVALID", error.message, null)
            } catch (error: Exception) {
                GlobalState.log("Update installation failed: $error")
                result.error("APK_INSTALL_FAILED", error.toString(), null)
            }
        }
    }

    @Volatile
    private var updateEngineAttached = false

    private val updateInstallObserver: (UpdateInstallStatus) -> Unit = { status ->
        onMainThread {
            if (updateEngineAttached) channel.invokeMethod("updateInstallChanged", status.wireValue)
        }
    }

    private fun openAppSettings(): Boolean {
        val activity = activity ?: return false
        return try {
            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = "package:${GlobalState.application.packageName}".toUri()
            }
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    // Only files staged under cache/reports are exposed; the provider paths
    // grant nothing else.
    private fun shareFile(path: String, mimeType: String, text: String?): Boolean {
        val activity = activity ?: return false
        val app = GlobalState.application
        val file = File(path).canonicalFile
        val reports = File(app.cacheDir, "reports").canonicalFile
        if (file.parentFile != reports || !file.isFile) return false
        return try {
            val uri = FileProvider.getUriForFile(app, "${app.packageName}.fileProvider", file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = mimeType
                putExtra(Intent.EXTRA_STREAM, uri)
                if (!text.isNullOrEmpty()) putExtra(Intent.EXTRA_TEXT, text)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(Intent.createChooser(send, null))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun shareText(text: String): Boolean {
        val activity = activity ?: return false
        if (text.isEmpty()) return false
        return try {
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
            }
            activity.startActivity(Intent.createChooser(send, null))
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun updateExcludeFromRecents(value: Boolean?) {
        val taskId = activity?.taskId ?: return
        val am = getSystemService(GlobalState.application, ActivityManager::class.java)
        val task = am?.appTasks?.firstOrNull {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                it.taskInfo?.taskId == taskId
            } else {
                it.taskInfo?.id == taskId
            }
        }
        task?.setExcludeFromRecents(value ?: false)
    }

    fun requestNotificationPermission(callback: (Boolean) -> Unit) = onMainThread {
        requestNotificationCallback.replace(callback, supersededValue = false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val permission = ContextCompat.checkSelfPermission(
                GlobalState.application,
                Manifest.permission.POST_NOTIFICATIONS,
            )
            if (permission == PackageManager.PERMISSION_GRANTED || skipNotificationPermissionRequest) {
                invokeRequestNotificationCallback(true)
                return@onMainThread
            }
            if (isRequestingNotificationPermission) {
                return@onMainThread
            }
            isRequestingNotificationPermission = true
            activity?.let {
                ActivityCompat.requestPermissions(
                    it,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    NOTIFICATION_PERMISSION_REQUEST_CODE,
                )
            } ?: invokeRequestNotificationCallback(true)
            return@onMainThread
        }
        invokeRequestNotificationCallback(true)
    }

    private fun invokeRequestNotificationCallback(shouldStart: Boolean) {
        isRequestingNotificationPermission = false
        requestNotificationCallback.resolve(shouldStart)
    }

    fun requestLocalNetworkPermission(callback: (Boolean) -> Unit) = onMainThread {
        requestLocalNetworkCallback.replace(callback, supersededValue = false)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.CINNAMON_BUN || hasLocalNetworkPermission()) {
            invokeRequestLocalNetworkCallback(true)
            return@onMainThread
        }
        if (skipLocalNetworkPermissionRequest) {
            invokeRequestLocalNetworkCallback(false)
            return@onMainThread
        }
        if (isRequestingLocalNetworkPermission) {
            return@onMainThread
        }
        val activity = activity
        if (activity == null) {
            invokeRequestLocalNetworkCallback(false)
            return@onMainThread
        }
        isRequestingLocalNetworkPermission = true
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.ACCESS_LOCAL_NETWORK),
            LOCAL_NETWORK_PERMISSION_REQUEST_CODE,
        )
    }

    private fun hasLocalNetworkPermission(): Boolean = ContextCompat.checkSelfPermission(
        GlobalState.application,
        Manifest.permission.ACCESS_LOCAL_NETWORK,
    ) == PackageManager.PERMISSION_GRANTED

    private fun invokeRequestLocalNetworkCallback(granted: Boolean) {
        isRequestingLocalNetworkPermission = false
        requestLocalNetworkCallback.resolve(granted)
    }

    private fun requestInstalledAppsPermission(callback: (Boolean) -> Unit) = onMainThread {
        requestInstalledAppsCallback.replace(callback, supersededValue = false)
        val activity = activity
        if (packageResolver.hasInstalledAppsPermission()) {
            invokeRequestInstalledAppsCallback(true)
            return@onMainThread
        }
        if (activity == null) {
            invokeRequestInstalledAppsCallback(false)
            return@onMainThread
        }
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(PackageResolver.GET_INSTALLED_APPS),
            INSTALLED_APPS_PERMISSION_REQUEST_CODE,
        )
    }

    private fun invokeRequestInstalledAppsCallback(granted: Boolean) {
        if (granted) {
            packageResolver.invalidate()
        }
        requestInstalledAppsCallback.resolve(granted)
    }

    fun prepareVpn(needPrepare: Boolean, callback: (Boolean) -> Unit) = onMainThread {
        vpnPrepareCallback.replace(callback, supersededValue = false)
        if (!needPrepare) {
            invokeVpnPrepareCallback(true)
            return@onMainThread
        }
        val intent = VpnService.prepare(GlobalState.application)
        if (intent != null) {
            val activity = activity
            if (activity == null) {
                invokeVpnPrepareCallback(false)
            } else {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(intent, VPN_PERMISSION_REQUEST_CODE)
            }
            return@onMainThread
        }
        invokeVpnPrepareCallback(true)
    }

    // Posted rather than run where the cancellation lands, so it stays ordered
    // behind the prepareVpn that installed the callback it is cancelling.
    fun cancelVpnPreparation(callback: (Boolean) -> Unit) = onMainThread {
        vpnPrepareCallback.cancel(callback)
    }

    private fun invokeVpnPrepareCallback(granted: Boolean) {
        vpnPrepareCallback.resolve(granted)
    }

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        channel =
            MethodChannel(flutterPluginBinding.binaryMessenger, "${Components.PACKAGE_NAME}/app")
        channel.setMethodCallHandler(this)
        updateEngineAttached = true
        UpdateInstaller.observe(updateInstallObserver)
        watchPackageChanges(flutterPluginBinding.applicationContext)
    }

    private fun watchPackageChanges(context: Context) {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED)
            addAction(Intent.ACTION_PACKAGE_REPLACED)
            addAction(Intent.ACTION_PACKAGE_FULLY_REMOVED)
            addDataScheme("package")
        }
        context.registerReceiverCompat(packageChangeReceiver, filter)
        packageChangeContext = context
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        updateEngineAttached = false
        UpdateInstaller.removeObserver(updateInstallObserver)
        packageChangeContext?.unregisterReceiver(packageChangeReceiver)
        packageChangeContext = null
        channel.setMethodCallHandler(null)
        scope.cancel()
        invokeVpnPrepareCallback(false)
        invokeRequestNotificationCallback(false)
        notificationSettingsCallback.resolve(false)
        invokeRequestLocalNetworkCallback(false)
        invokeRequestInstalledAppsCallback(false)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachToActivity(binding)
    }

    private fun attachToActivity(binding: ActivityPluginBinding) {
        detachFromActivity()
        activityBinding = binding
        activity = binding.activity
        binding.addActivityResultListener(activityResultListener)
        binding.addRequestPermissionsResultListener(permissionsResultListener)
        if (isTelevision) {
            ViewCompat.setOnApplyWindowInsetsListener(
                binding.activity.window.decorView,
                imeInsetsListener,
            )
        }
    }

    private fun detachFromActivity() {
        if (isTelevision) {
            activity?.window?.decorView?.let {
                ViewCompat.setOnApplyWindowInsetsListener(it, null)
            }
            reportFloatingIme(false)
        }
        activity = null
        val binding = activityBinding ?: return
        activityBinding = null
        binding.removeActivityResultListener(activityResultListener)
        binding.removeRequestPermissionsResultListener(permissionsResultListener)
    }

    private fun reportFloatingIme(floating: Boolean) {
        if (floating == floatingIme) {
            return
        }
        floatingIme = floating
        channel.invokeMethod("floatingImeChanged", floating)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachFromActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        channel.invokeMethod("exit", null)
        detachFromActivity()
        invokeVpnPrepareCallback(false)
        invokeRequestNotificationCallback(false)
        notificationSettingsCallback.resolve(false)
        invokeRequestLocalNetworkCallback(false)
        invokeRequestInstalledAppsCallback(false)
    }

    private fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != VPN_PERMISSION_REQUEST_CODE) {
            return false
        }
        invokeVpnPrepareCallback(resultCode == Activity.RESULT_OK)
        return true
    }

    private fun onRequestPermissionsResultListener(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ): Boolean = when (requestCode) {
        NOTIFICATION_SETTINGS_PERMISSION_REQUEST_CODE -> {
            notificationSettingsCallback.resolve(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            true
        }

        NOTIFICATION_PERMISSION_REQUEST_CODE -> {
            skipNotificationPermissionRequest = true
            invokeRequestNotificationCallback(true)
            true
        }

        INSTALLED_APPS_PERMISSION_REQUEST_CODE -> {
            invokeRequestInstalledAppsCallback(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED,
            )
            true
        }

        LOCAL_NETWORK_PERMISSION_REQUEST_CODE -> {
            skipLocalNetworkPermissionRequest = true
            invokeRequestLocalNetworkCallback(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED,
            )
            true
        }

        else -> false
    }

    private companion object {
        val SHORTCUT_ORDER = listOf(QuickAction.START, QuickAction.STOP, QuickAction.TOGGLE)
        const val VPN_PERMISSION_REQUEST_CODE = 1001
        const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1002
        const val INSTALLED_APPS_PERMISSION_REQUEST_CODE = 1003
        const val LOCAL_NETWORK_PERMISSION_REQUEST_CODE = 1004
        const val NOTIFICATION_SETTINGS_PERMISSION_REQUEST_CODE = 1005
    }
}
