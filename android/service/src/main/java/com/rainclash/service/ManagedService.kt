package com.rainclash.service

import android.app.Service
import android.content.ComponentCallbacks2
import com.rainclash.common.BroadcastAction
import com.rainclash.common.GlobalState
import com.rainclash.common.sendBroadcast
import com.rainclash.core.Core

interface ManagedService {
    fun start()

    fun stop()

    fun setOnDemandPaused(paused: Boolean, fullStop: Boolean): Boolean =
        Core.setOnDemandPaused(paused, fullStop)
}

internal fun Service.notifyVpnStartRequested() {
    GlobalState.log("VPN start requested")
    BroadcastAction.VPN_START_REQUESTED.sendBroadcast()
}

internal fun Service.notifyVpnRevoked() {
    GlobalState.log("VPN permission revoked")
    BroadcastAction.VPN_REVOKED.sendBroadcast()
}

// UI_HIDDEN reaches the services too, since they share the activity's process,
// and Android 14 stopped delivering the running levels this answers to.
@Suppress("DEPRECATION")
internal fun trimCoreMemory(level: Int) {
    if (level == ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW ||
        level == ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL
    ) {
        Core.forceGC()
    }
}
