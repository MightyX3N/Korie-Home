package io.github.mightyx3n.korie

import android.accessibilityservice.AccessibilityService
import android.app.ActivityManager
import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.service.notification.NotificationListenerService
import android.view.accessibility.AccessibilityEvent

/**
 * What Control Center shows and does: sleep (Power Off and the Sleep Timer), memory, Wi-Fi, Do
 * Not Disturb, the sound output and the navigation sounds.
 *
 * Sleep: Android lets an app turn the screen off with DevicePolicyManager.lockNow() once the user
 * makes it a device admin (force-lock only). Android TV often has no device admin at all; there
 * the user turns on Korie's accessibility switch instead, which can only press the lock button.
 */
object KorieControls {
    private const val PREFS = "korie.controls"

    // ------------------------------------------------------------------ sleep

    fun admin(c: Context) = ComponentName(c, KorieAdmin::class.java)

    /** Android's device admin exists on this TV. */
    fun adminWorks(c: Context) = c.packageManager.hasSystemFeature(PackageManager.FEATURE_DEVICE_ADMIN)

    fun canSleep(c: Context): Boolean {
        val dpm = c.getSystemService(DevicePolicyManager::class.java)
        return (dpm != null && dpm.isAdminActive(admin(c))) || KoriePower.instance != null
    }

    /** Puts the TV to sleep now. False when Korie may not (see [canSleep]). */
    fun sleepNow(c: Context): Boolean {
        val dpm = c.getSystemService(DevicePolicyManager::class.java)
        if (dpm != null && dpm.isAdminActive(admin(c))) {
            dpm.lockNow()
            return true
        }
        val p = KoriePower.instance ?: return false
        return Build.VERSION.SDK_INT >= 28 && p.performGlobalAction(AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN)
    }

    /** How Korie can be allowed to sleep the TV here: "admin", "accessibility" or "none". */
    fun sleepWay(c: Context): String {
        if (adminWorks(c)) return "admin"
        val i = Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS)
        val cn = i.resolveActivity(c.packageManager)
        return if (cn == null || cn.className.contains("Stub")) "none" else "accessibility"
    }

    fun adminRequest(c: Context): Intent = Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
        .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, admin(c))
        .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, "Lets Korie turn the screen off for Power Off and the Sleep Timer. It can't do anything else.")

    private fun sleepIntent(c: Context) = PendingIntent.getBroadcast(
        c, 0, Intent(c, KorieSleepReceiver::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Sleep in [minutes] (0: no timer). Kept by Android's alarms, so it works with Korie closed. */
    fun setSleepTimer(c: Context, minutes: Int) {
        val am = c.getSystemService(AlarmManager::class.java)
        am.cancel(sleepIntent(c))
        val at = if (minutes > 0) System.currentTimeMillis() + minutes * 60_000L else 0L
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong("sleepAt", at).apply()
        if (minutes > 0) am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, sleepIntent(c))
    }

    /** Minutes left on the Sleep Timer; 0 when it is off. */
    fun sleepLeft(c: Context): Int {
        val left = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getLong("sleepAt", 0) - System.currentTimeMillis()
        return if (left > 0) Math.ceil(left / 60_000.0).toInt() else 0
    }

    fun sleepTimerDone(c: Context) {
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong("sleepAt", 0).apply()
        sleepNow(c)
    }

    // ------------------------------------------------------------------ memory

    fun memoryUsed(c: Context): Double {
        val mi = ActivityManager.MemoryInfo()
        c.getSystemService(ActivityManager::class.java).getMemoryInfo(mi)
        return if (mi.totalMem > 0) 1.0 - mi.availMem.toDouble() / mi.totalMem else 0.0
    }

    /** An app opened from Korie; Clean closes these (Android hides other apps' processes). */
    fun noteLaunched(c: Context, pkg: String) {
        if (pkg.isEmpty() || pkg == c.packageName) return
        val p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val l = (p.getString("recent", "") ?: "").split(",").filter { it.isNotEmpty() && it != pkg }.toMutableList()
        l.add(0, pkg)
        p.edit().putString("recent", l.take(12).joinToString(",")).apply()
    }

    /** Closes the apps opened from Korie since the last clean: how many, and the memory freed (MB). */
    fun cleanMemory(c: Context): Map<String, Any> {
        val am = c.getSystemService(ActivityManager::class.java)
        val p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val apps = (p.getString("recent", "") ?: "").split(",").filter {
            it.isNotEmpty() && try { c.packageManager.getPackageInfo(it, 0); true } catch (e: Exception) { false }
        }
        val before = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }.availMem
        for (pkg in apps) {
            try { am.killBackgroundProcesses(pkg) } catch (e: Exception) { }
        }
        p.edit().remove("recent").apply()
        Thread.sleep(800)
        val after = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }.availMem
        return mapOf("apps" to apps.size, "freed" to ((after - before).coerceAtLeast(0) / (1024 * 1024)).toInt())
    }

    // ------------------------------------------------------------------ Wi-Fi, sound, Do Not Disturb

    /** The network: its Wi-Fi name (needs precise location), "Ethernet", "Connected" or "Not Connected". */
    fun network(c: Context): String = try {
        val cm = c.getSystemService(ConnectivityManager::class.java)
        val nc = cm.getNetworkCapabilities(cm.activeNetwork)
        when {
            nc == null -> "Not Connected"
            nc.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "Ethernet"
            !nc.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Connected"
            else -> {
                @Suppress("DEPRECATION")
                val ssid = c.applicationContext.getSystemService(WifiManager::class.java).connectionInfo?.ssid
                if (ssid == null || ssid.contains("unknown ssid")) "Connected" else ssid.replace("\"", "")
            }
        }
    } catch (e: Exception) {
        "Connected"
    }

    fun audioOutput(c: Context): String {
        val am = c.getSystemService(AudioManager::class.java)
        for (d in am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            when (d.type) {
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> return d.productName.toString()
                AudioDeviceInfo.TYPE_HDMI_ARC, AudioDeviceInfo.TYPE_HDMI_EARC -> return "HDMI ARC"
            }
        }
        return "TV Speakers"
    }

    fun dndOn(c: Context) =
        c.getSystemService(NotificationManager::class.java).currentInterruptionFilter > NotificationManager.INTERRUPTION_FILTER_ALL

    /** Turns Do Not Disturb on or off; false when Korie has no notification access (needed for it). */
    fun toggleDnd(c: Context): Boolean {
        val l = KorieNotifications.instance ?: return false
        l.requestInterruptionFilter(
            if (dndOn(c)) NotificationListenerService.INTERRUPTION_FILTER_ALL else NotificationListenerService.INTERRUPTION_FILTER_PRIORITY,
        )
        return true
    }

    /** Android's own focus sounds: "up", "down", "left", "right" or "select". */
    fun sound(c: Context, kind: String) {
        val fx = when (kind) {
            "up" -> AudioManager.FX_FOCUS_NAVIGATION_UP
            "down" -> AudioManager.FX_FOCUS_NAVIGATION_DOWN
            "left" -> AudioManager.FX_FOCUS_NAVIGATION_LEFT
            "right" -> AudioManager.FX_FOCUS_NAVIGATION_RIGHT
            else -> AudioManager.FX_KEY_CLICK
        }
        c.getSystemService(AudioManager::class.java).playSoundEffect(fx, 0.6f)
    }
}

/** The device admin Korie asks for: force-lock only (see res/xml/korie_admin.xml). */
class KorieAdmin : DeviceAdminReceiver()

/** The Sleep Timer's alarm. */
class KorieSleepReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) = KorieControls.sleepTimerDone(c)
}

/**
 * Korie's accessibility switch, for TVs without device admin: it can only press the lock button
 * (sleep). It reads no screen content and gets no events it uses.
 */
class KoriePower : AccessibilityService() {
    companion object {
        @Volatile var instance: KoriePower? = null
    }

    override fun onServiceConnected() {
        instance = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        instance = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}
}
