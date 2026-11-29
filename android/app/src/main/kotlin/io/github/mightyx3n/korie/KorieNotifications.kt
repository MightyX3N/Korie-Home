package io.github.mightyx3n.korie

import android.service.notification.NotificationListenerService

/**
 * Exists so the user can give Korie notification access, which Android requires before Korie may
 * read other apps' media sessions (what is playing, for the top-right corner) or turn Do Not
 * Disturb on and off (Control Center). Korie reads no notifications.
 */
class KorieNotifications : NotificationListenerService() {
    companion object {
        @Volatile var instance: KorieNotifications? = null
    }

    override fun onListenerConnected() {
        instance = this
    }

    override fun onListenerDisconnected() {
        instance = null
    }
}
