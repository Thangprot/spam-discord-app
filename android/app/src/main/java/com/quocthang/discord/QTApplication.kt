package com.quocthang.discord

import android.app.Application
import com.quocthang.discord.security.AppIntegrityAuditor
import com.quocthang.discord.security.PersistentStorage

class QTApplication : Application() {
    companion object {
        lateinit var instance: QTApplication
            private set
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        PersistentStorage.init(this)
        AppIntegrityAuditor.init(this)
    }
}
