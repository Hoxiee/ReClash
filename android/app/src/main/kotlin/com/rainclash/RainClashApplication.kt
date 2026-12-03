package com.rainclash

import android.app.Application
import android.content.Context
import com.rainclash.common.GlobalState

class RainClashApplication : Application() {
    override fun attachBaseContext(base: Context?) {
        super.attachBaseContext(base)
        GlobalState.init(this)
    }
}
