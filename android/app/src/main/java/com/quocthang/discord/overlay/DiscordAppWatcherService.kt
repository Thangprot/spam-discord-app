package com.quocthang.discord.overlay

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import com.quocthang.discord.discord.StudioController

/**
 * Optional lightweight AccessibilityService that ONLY detects foreground package transitions
 * (does NOT read screen text or window content: canRetrieveWindowContent="false").
 */
class DiscordAppWatcherService : AccessibilityService() {
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val pkg = event.packageName?.toString() ?: return
            if (pkg == "com.discord" || pkg == packageName) {
                StudioController.setDiscordForeground(pkg == "com.discord")
            } else if (!pkg.startsWith("com.android.systemui")) {
                StudioController.setDiscordForeground(false)
            }
        }
    }

    override fun onInterrupt() {}
}
