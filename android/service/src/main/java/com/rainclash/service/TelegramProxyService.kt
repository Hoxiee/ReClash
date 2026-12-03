package com.rainclash.service

import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.google.gson.Gson
import com.google.gson.JsonObject
import com.rainclash.common.Components
import com.rainclash.common.GlobalState
import com.rainclash.common.ensureNotificationChannel
import com.rainclash.common.startForeground
import com.rainclash.common.toPendingIntent
import com.rainclash.core.Core
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The relay's desired state. It is written here, on the platform thread, and
 * persisted, because Android restarts a sticky service with no intent and no
 * Flutter engine: Telegram goes offline when the relay dies, so the relay has to
 * come back without the app.
 */
object TelegramProxy {
    private const val PREFERENCES = "telegram_proxy"
    private const val KEY_PARAMS = "params"
    private const val KEY_AUTOSTART = "autostart"
    private const val KEY_STOPPED_BY_USER = "stoppedByUser"

    @Volatile
    internal var serviceRunning = false

    private val mutableStops = MutableStateFlow(0L)
    val stops = mutableStops.asStateFlow()

    private val preferences
        get() = GlobalState.application.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)

    val desiredParams: String?
        get() = preferences.getString(KEY_PARAMS, null)

    val autostart: Boolean
        get() = preferences.getBoolean(KEY_AUTOSTART, false)

    fun request(context: Context, params: String?, autostart: Boolean) {
        preferences.edit()
            .putString(KEY_PARAMS, params)
            .putBoolean(KEY_AUTOSTART, autostart)
            .putBoolean(KEY_STOPPED_BY_USER, false)
            .apply()
        if (params == null) invoke(params = null)
        // Off also goes through the service while it runs: a stopService that overtakes a
        // pending startForegroundService crashes the app with a missed startForeground.
        if (params != null || serviceRunning) {
            ContextCompat.startForegroundService(context, Intent(context, TelegramProxyService::class.java))
        }
    }

    fun stopFromNotification() {
        preferences.edit()
            .putString(KEY_PARAMS, null)
            .putBoolean(KEY_STOPPED_BY_USER, true)
            .apply()
        invoke(params = null)
        mutableStops.value++
    }

    fun consumeStoppedByUser(): Boolean {
        val stopped = preferences.getBoolean(KEY_STOPPED_BY_USER, false)
        if (stopped) preferences.edit().putBoolean(KEY_STOPPED_BY_USER, false).apply()
        return stopped
    }

    fun invoke(params: String?) {
        val arguments = params?.let { Gson().fromJson(it, JsonObject::class.java) }
            ?: JsonObject().apply { addProperty("enabled", false) }
        call("setTelegramProxy", arguments)
    }

    fun resetConnections() = call("telegramProxyResetConnections", null)

    private fun call(method: String, arguments: JsonObject?) {
        val data = JsonObject().apply {
            addProperty("method", method)
            add("arguments", arguments)
        }
        Core.invokeMethod(data.toString()) {}
    }
}

class TelegramProxyService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastNetwork: Network? = null
    private var lastResetAt = 0L
    private val resetRunnable = Runnable {
        val now = SystemClock.elapsedRealtime()
        if (now - lastResetAt < RESET_THROTTLE_MS) return@Runnable
        lastResetAt = now
        TelegramProxy.resetConnections()
    }
    private val renewWakeLock = object : Runnable {
        override fun run() {
            acquireWakeLock()
            handler.postDelayed(this, WAKE_LOCK_RENEW_MS)
        }
    }
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            val changed = lastNetwork != null && lastNetwork != network
            lastNetwork = network
            if (changed) scheduleReset()
        }

        override fun onLost(network: Network) {
            if (lastNetwork != network) return
            lastNetwork = null
            scheduleReset()
        }
    }

    private fun scheduleReset() {
        handler.removeCallbacks(resetRunnable)
        handler.postDelayed(resetRunnable, RESET_DEBOUNCE_MS)
    }

    private fun acquireWakeLock() {
        val lock = wakeLock
            ?: getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rainclash:telegram-proxy")
                ?.also {
                    it.setReferenceCounted(false)
                    wakeLock = it
                }
        lock?.acquire(WAKE_LOCK_TIMEOUT_MS)
    }

    private fun releaseWakeLock() {
        handler.removeCallbacks(renewWakeLock)
        wakeLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
    }

    override fun onBind(intent: Intent): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        TelegramProxy.serviceRunning = true
        getSystemService(ConnectivityManager::class.java)?.registerDefaultNetworkCallback(networkCallback)
    }

    override fun onDestroy() {
        TelegramProxy.serviceRunning = false
        getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(networkCallback)
        handler.removeCallbacks(resetRunnable)
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val params = TelegramProxy.desiredParams
        // startForegroundService obliges a startForeground even when the answer is to stop.
        startForeground(buildNotification(params), GlobalState.TELEGRAM_PROXY_NOTIFICATION_ID)
        if (intent?.action == ACTION_STOP) {
            TelegramProxy.stopFromNotification()
            releaseWakeLock()
            stopSelf()
            return START_NOT_STICKY
        }
        if (params == null) {
            releaseWakeLock()
            stopSelf()
            return START_NOT_STICKY
        }
        TelegramProxy.invoke(params)
        handler.removeCallbacks(renewWakeLock)
        renewWakeLock.run()
        return START_STICKY
    }

    private fun buildNotification(params: String?): android.app.Notification {
        ensureNotificationChannel()
        val labels = params?.let { Gson().fromJson(it, JsonObject::class.java) }
        val stopIntent = Intent(this, TelegramProxyService::class.java).setAction(ACTION_STOP)
        val stop = PendingIntent.getForegroundService(
            this,
            0,
            stopIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = Intent(Intent.ACTION_MAIN).apply {
            component = Components.mainActivity
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return NotificationCompat.Builder(this, GlobalState.NOTIFICATION_CHANNEL).apply {
            setSmallIcon(R.drawable.ic)
            setContentTitle(labels?.get("notificationTitle")?.asString ?: "Telegram")
            setContentIntent(open.toPendingIntent)
            setPriority(NotificationCompat.PRIORITY_LOW)
            setCategory(NotificationCompat.CATEGORY_SERVICE)
            setOngoing(true)
            setOnlyAlertOnce(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                foregroundServiceBehavior = NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE
            }
            addAction(0, labels?.get("notificationStop")?.asString ?: "Stop", stop)
        }.build()
    }

    private companion object {
        const val ACTION_STOP = "com.rainclash.service.TELEGRAM_PROXY_STOP"
        const val WAKE_LOCK_TIMEOUT_MS = 30 * 60 * 1000L
        const val WAKE_LOCK_RENEW_MS = 25 * 60 * 1000L
        const val RESET_DEBOUNCE_MS = 1_000L
        const val RESET_THROTTLE_MS = 3_000L
    }
}

class TelegramProxyBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in BOOT_ACTIONS) return
        if (TelegramProxy.desiredParams == null || !TelegramProxy.autostart) return
        ContextCompat.startForegroundService(context, Intent(context, TelegramProxyService::class.java))
    }

    private companion object {
        val BOOT_ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON",
        )
    }
}
