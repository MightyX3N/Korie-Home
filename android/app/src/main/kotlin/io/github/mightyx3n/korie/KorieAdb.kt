package io.github.mightyx3n.korie

import android.app.AppOpsManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Process
import android.provider.Settings
import io.github.muntashirakon.adb.AbsAdbConnectionManager
import io.github.muntashirakon.adb.android.AdbMdns
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.File
import java.math.BigInteger
import java.net.InetAddress
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.cert.Certificate
import java.security.cert.CertificateFactory
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Date
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Korie's setup ("Allow Everything"): Korie talks to its own TV's adb once, the way ADB TV does,
 * and gives itself what Android blocks for apps not installed from the Play Store.
 *
 * Android TV 13 and later: Wireless debugging, paired once with the code the TV shows.
 * Older TVs (Shield): Network debugging on port 5555; the TV asks "Allow debugging?" once.
 * The connection is libadb-android (Apache-2.0 or GPL-3.0); its pairing uses spake2-java (LGPL-3.0).
 */
class KorieAdb private constructor(private val app: Context) : AbsAdbConnectionManager() {
    companion object {
        @Volatile private var one: KorieAdb? = null
        fun of(c: Context): KorieAdb = one ?: synchronized(this) { one ?: KorieAdb(c.applicationContext).also { one = it } }

        /** A separate connection with the same key, to another TV ("Your TVs"); speaks TLS when that TV asks. */
        fun another(c: Context): KorieAdb = KorieAdb(c.applicationContext).also { it.setApi(maxOf(Build.VERSION.SDK_INT, 30)) }

        /** The eight things Korie needs, in the order the Permissions page lists them. */
        val KEYS = listOf("accessibility", "home", "notifications", "location", "listings", "install", "secure", "restricted")
    }

    private val key: PrivateKey
    private val cert: Certificate

    init {
        setApi(Build.VERSION.SDK_INT)
        // Long enough for someone to answer the TV's "Allow debugging?" with the remote.
        setTimeout(60, TimeUnit.SECONDS)
        val keyFile = File(app.filesDir, "adb/key")
        val certFile = File(app.filesDir, "adb/cert")
        if (keyFile.exists() && certFile.exists()) {
            key = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(keyFile.readBytes()))
            cert = certFile.inputStream().use { CertificateFactory.getInstance("X.509").generateCertificate(it) }
        } else {
            // Korie's own key, kept so the TV remembers Korie after pairing once.
            val pair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
            val name = X500Name("CN=Korie")
            val now = System.currentTimeMillis()
            val holder = JcaX509v3CertificateBuilder(
                name, BigInteger.valueOf(now), Date(now - 86_400_000L), Date(now + 30L * 365 * 86_400_000L), name, pair.public,
            ).build(JcaContentSignerBuilder("SHA256withRSA").build(pair.private))
            key = pair.private
            cert = JcaX509CertificateConverter().getCertificate(holder)
            keyFile.parentFile?.mkdirs()
            keyFile.writeBytes(key.encoded)
            certFile.writeBytes(cert.encoded)
        }
    }

    override fun getPrivateKey(): PrivateKey = key
    override fun getCertificate(): Certificate = cert
    override fun getDeviceName(): String = "Korie"

    // ------------------------------------------------------------------ what this TV has

    /**
     * "network": adb on port 5555 (older TVs' Network debugging, or a TV where it was opened before,
     * as many ADB TV guides do); the TV asks "Allow debugging?" once. Else "wireless" (Android TV 13
     * and later: Wireless debugging with a pairing code). Call off the main thread.
     */
    /**
     * How Korie reaches its own TV: "network" when adb listens on port 5555 (USB debugging on most
     * TVs, Network debugging on the Shield), otherwise "wireless" (Wireless debugging, paired with a code).
     */
    fun way(): String = if (portOpen(5555) || Build.VERSION.SDK_INT < 30) "network" else "wireless"

    /** Wireless debugging with a pairing code exists from Android 11. */
    fun codeOk(): Boolean = Build.VERSION.SDK_INT >= 30

    /** adb is already listening on 5555: nothing to turn on, just connect. */
    fun ready(): Boolean = portOpen(5555)

    private fun portOpen(port: Int): Boolean = try {
        java.net.Socket().use { it.connect(java.net.InetSocketAddress("127.0.0.1", port), 300); true }
    } catch (e: Exception) {
        false
    }

    fun developerOn() = Settings.Global.getInt(app.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1

    fun debuggingOn(): Boolean =
        if (way() == "wireless") Settings.Global.getInt(app.contentResolver, "adb_wifi_enabled", 0) == 1
        else Settings.Global.getInt(app.contentResolver, Settings.Global.ADB_ENABLED, 0) == 1

    /** On a cable: Android allows Wireless debugging on Wi-Fi only. */
    fun onCable(): Boolean {
        val cm = app.getSystemService(ConnectivityManager::class.java)
        val nc = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return nc.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    // ------------------------------------------------------------------ the eight permissions

    /**
     * The TV's own home apps, which keep Home from opening Korie on most TVs: Google TV's launcher,
     * its setup app (which turns the launcher back on when it alone is off) and Android TV's launcher.
     * Same list as stockHome in lib/desktop/tvs.dart.
     */
    private val stockHome = listOf(
        "com.google.android.tungsten.setupwraith",
        "com.google.android.apps.tv.launcherx",
        "com.google.android.tvlauncher",
    )

    /** The ones this TV has and are still on. */
    private fun stockHomeOn(): List<String> = stockHome.filter {
        try { app.packageManager.getApplicationInfo(it, 0).enabled } catch (e: PackageManager.NameNotFoundException) { false }
    }

    fun status(): Map<String, Boolean> {
        val pkg = app.packageName
        val pm = app.packageManager
        fun granted(p: String) = app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED
        val access = Settings.Secure.getString(app.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: ""
        val listeners = Settings.Secure.getString(app.contentResolver, "enabled_notification_listeners") ?: ""
        val home = pm.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)
        return mapOf(
            "accessibility" to (KoriePower.instance != null || access.split(":").any { it.startsWith("$pkg/") }),
            // Home opens Korie only once all of the TV's own home apps are off.
            "home" to (home?.activityInfo?.packageName == pkg && stockHomeOn().isEmpty()),
            "notifications" to listeners.split(":").any { it.startsWith("$pkg/") },
            "location" to granted(android.Manifest.permission.ACCESS_FINE_LOCATION),
            "listings" to granted("android.permission.READ_TV_LISTINGS"),
            "install" to (Build.VERSION.SDK_INT < 26 || pm.canRequestPackageInstalls()),
            "secure" to granted(android.Manifest.permission.WRITE_SECURE_SETTINGS),
            "restricted" to restrictedAllowed(),
        )
    }

    /**
     * Android 13 and later block some settings for apps from outside a store until this is allowed.
     * Android 14 hides this value from the app itself, so when it can't be read Korie goes by where it
     * was installed from, or by what setup set and checked over adb.
     */
    private fun restrictedAllowed(): Boolean {
        if (Build.VERSION.SDK_INT < 33) return true
        try {
            val ops = app.getSystemService(AppOpsManager::class.java)
            val mode = ops.unsafeCheckOpNoThrow("android:access_restricted_settings", Process.myUid(), app.packageName)
            return mode == AppOpsManager.MODE_ALLOWED || mode == AppOpsManager.MODE_DEFAULT
        } catch (e: Exception) {
            android.util.Log.i("korie", "setup: restricted settings not readable: ${e.javaClass.simpleName}")
        }
        if (prefs().getBoolean("restrictedSet", false)) return true
        return try {
            val from = app.packageManager.getInstallSourceInfo(app.packageName).installingPackageName
            from == "com.android.vending" || from == "com.amazon.venezia"
        } catch (e: Exception) {
            false
        }
    }

    private fun prefs() = app.getSharedPreferences("korie_setup", Context.MODE_PRIVATE)

    // ------------------------------------------------------------------ connecting

    /** Waits for this TV's pairing screen ("Pair device with pairing code") and gives its port. */
    fun findPairing(timeoutMs: Long): Pair<InetAddress, Int>? {
        val found = AtomicReference<Pair<InetAddress, Int>?>(null)
        val latch = CountDownLatch(1)
        val mdns = AdbMdns(app, AdbMdns.SERVICE_TYPE_TLS_PAIRING) { host, port ->
            if (host != null && port > 0) {
                found.set(host to port)
                latch.countDown()
            }
        }
        mdns.start()
        try {
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } finally {
            mdns.stop()
        }
        return found.get()
    }

    /** Pairs with this TV using the code it shows. */
    fun pairWith(host: InetAddress, port: Int, code: String): Boolean = pair(host.hostAddress ?: "127.0.0.1", port, code)

    /** Connects to this TV's adb; true when connected. */
    fun connectHere(): Boolean {
        if (isConnected) return true
        return if (way() == "wireless") connectTls(app, 20_000) else connect("127.0.0.1", 5555)
    }

    /** Runs a shell command on this TV and gives what it printed. */
    fun shell(cmd: String): String {
        val s = openStream("shell:$cmd")
        val out = StringBuilder()
        s.openInputStream().use { input ->
            val buf = ByteArray(4096)
            while (true) {
                val n = try { input.read(buf) } catch (e: Exception) { -1 }
                if (n <= 0) break
                out.append(String(buf, 0, n))
            }
        }
        return out.toString()
    }

    /**
     * Gives Korie each of the eight in turn (restricted settings first: the others depend on it),
     * telling [progress] which one is done. Gives the new status.
     */
    fun allowEverything(progress: (String, Boolean) -> Unit): Map<String, Boolean> {
        val pkg = app.packageName
        val power = ComponentName(app, KoriePower::class.java).flattenToString()
        val listener = ComponentName(app, KorieNotifications::class.java).flattenToString()
        val steps = listOf(
            "restricted" to listOf("appops set $pkg ACCESS_RESTRICTED_SETTINGS allow"),
            "secure" to listOf("pm grant $pkg android.permission.WRITE_SECURE_SETTINGS"),
            "accessibility" to listOf(accessibilityCommand(power), "settings put secure accessibility_enabled 1"),
            // Korie as Home first, and only if that worked the TV's own home apps off: the other way
            // round the TV is left with no home screen.
            "home" to listOf(
                // Korie as Home first, and only if that worked the TV's own home apps off (the other
                // way round the TV is left with no home screen): the setup app first, every one the TV
                // has, then twice more after a moment for any that something turned back on.
                "cmd package set-home-activity $pkg/.MainActivity && { " +
                    "for p in ${stockHome.joinToString(" ")}; do pm path \$p >/dev/null 2>&1 && pm disable-user --user 0 \$p; done; " +
                    "for i in 1 2; do sleep 2; for p in ${stockHome.joinToString(" ")}; do " +
                    "pm list packages -e --user 0 | grep -qx \"package:\$p\" && pm disable-user --user 0 \$p; done; done; }; true",
            ),
            "notifications" to listOf("cmd notification allow_listener $listener"),
            "location" to listOf(
                "pm grant $pkg android.permission.ACCESS_FINE_LOCATION", "pm grant $pkg android.permission.ACCESS_COARSE_LOCATION",
                "pm grant $pkg android.permission.BLUETOOTH_CONNECT",
            ),
            "listings" to listOf("pm grant $pkg android.permission.READ_TV_LISTINGS"),
            "install" to listOf("appops set $pkg REQUEST_INSTALL_PACKAGES allow"),
        )
        for ((k, cmds) in steps) {
            for (c in cmds) {
                try { shell(c) } catch (e: Exception) { android.util.Log.w("korie", "setup: '$c' failed", e) }
            }
            if (k == "restricted") {
                val now = try { shell("appops get $pkg ACCESS_RESTRICTED_SETTINGS") } catch (e: Exception) { "" }
                prefs().edit().putBoolean("restrictedSet", now.contains("allow")).apply()
            }
            Thread.sleep(250)
            progress(k, status()[k] == true)
        }
        return status()
    }

    /**
     * Once setup has run (on the TV or from Korie desktop), Korie holds "Protected settings" and puts
     * its accessibility switch and notification access back itself whenever Android turns them off.
     */
    fun repair() {
        if (app.checkSelfPermission(android.Manifest.permission.WRITE_SECURE_SETTINGS) != PackageManager.PERMISSION_GRANTED) return
        val cr = app.contentResolver
        val pkg = app.packageName
        fun addTo(setting: String, component: String) {
            val now = Settings.Secure.getString(cr, setting) ?: ""
            val list = now.split(":").filter { it.isNotBlank() }
            if (list.any { it.startsWith("$pkg/") }) return
            Settings.Secure.putString(cr, setting, (list + component).joinToString(":"))
            android.util.Log.i("korie", "setup: put $setting back")
        }
        addTo(Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, ComponentName(app, KoriePower::class.java).flattenToString())
        Settings.Secure.putInt(cr, Settings.Secure.ACCESSIBILITY_ENABLED, 1)
        addTo("enabled_notification_listeners", ComponentName(app, KorieNotifications::class.java).flattenToString())
    }

    /** Adds Korie's switch to the accessibility services already on, keeping the others. */
    private fun accessibilityCommand(power: String): String {
        val now = Settings.Secure.getString(app.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: ""
        val list = now.split(":").filter { it.isNotBlank() && !it.startsWith("${app.packageName}/") } + power
        return "settings put secure enabled_accessibility_services '${list.joinToString(":")}'"
    }

    /** Turns Wireless (or Network) debugging off again once Korie is done. */
    fun debuggingOff() {
        val setting = if (way() == "wireless") "adb_wifi_enabled" else "adb_enabled"
        try {
            if (app.checkSelfPermission(android.Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED) {
                try { disconnect() } catch (e: Exception) { }
                Settings.Global.putInt(app.contentResolver, setting, 0)
            } else {
                shell("settings put global $setting 0")
            }
        } catch (e: Exception) { }
    }
}
