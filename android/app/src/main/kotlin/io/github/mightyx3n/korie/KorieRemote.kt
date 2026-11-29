package io.github.mightyx3n.korie

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import io.github.muntashirakon.adb.AdbPairingRequiredException
import java.io.File
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * "Your TVs" on the TV: Korie sets up another TV on the network, the way Korie desktop does.
 * Same key as Korie's own setup; one connection per TV, kept while Korie runs.
 * Errors use the same words as korie-adb, so the Flutter side reads both alike.
 */
object KorieRemote {
    private val links = HashMap<String, KorieAdb>()

    private fun link(c: Context, target: String): KorieAdb = synchronized(links) { links.getOrPut(target) { KorieAdb.another(c) } }

    private fun hostPort(target: String): Pair<String, Int> {
        val i = target.lastIndexOf(':')
        return if (i < 0) target to 5555 else target.substring(0, i) to (target.substring(i + 1).toIntOrNull() ?: 5555)
    }

    private fun connected(c: Context, target: String): KorieAdb {
        val adb = link(c, target)
        if (adb.isConnected) return adb
        val (host, port) = hostPort(target)
        try {
            Socket().use { it.connect(InetSocketAddress(host, port), 4000) }
        } catch (e: Exception) {
            throw RuntimeException("the TV did not answer")
        }
        val ok = try {
            adb.connect(host, port)
        } catch (e: AdbPairingRequiredException) {
            throw RuntimeException("device does not trust this key over TLS; run `adb pair`")
        }
        if (!ok) throw RuntimeException("the TV did not allow debugging in time")
        return adb
    }

    /** Runs [cmd] on the TV at [target]; reconnects once if the old connection went away. */
    fun shell(c: Context, target: String, cmd: String): Map<String, Any> = try {
        mapOf("out" to runOnce(c, target, cmd))
    } catch (e: RuntimeException) {
        mapOf("error" to (e.message ?: "failed"))
    } catch (e: Exception) {
        try {
            link(c, target).disconnect()
        } catch (_: Exception) {
        }
        try {
            mapOf("out" to runOnce(c, target, cmd))
        } catch (e2: Exception) {
            mapOf("error" to (e2.message ?: "failed"))
        }
    }

    private fun runOnce(c: Context, target: String, cmd: String): String = connected(c, target).shell(cmd)

    fun pair(c: Context, host: String, port: Int, code: String): Map<String, Any> = try {
        if (link(c, "$host:pair").pair(host, port, code)) mapOf("paired" to true) else mapOf("error" to "pair: refused")
    } catch (e: Exception) {
        mapOf("error" to "pair: ${e.message}")
    }

    /** Installs this Korie (its own APK) on the TV at [target], keeping that TV's Korie settings. */
    fun installSelf(c: Context, target: String): Map<String, Any> = try {
        val apk = File(c.applicationInfo.sourceDir)
        val adb = connected(c, target)
        val stream = adb.openStream("exec:cmd package install -r -g -S ${apk.length()}")
        stream.openOutputStream().let { out ->
            apk.inputStream().use { it.copyTo(out, 64 * 1024) }
            out.flush()
        }
        val result = stream.openInputStream().bufferedReader().readText()
        if (result.contains("Success")) mapOf("installed" to true) else mapOf("error" to "install: ${result.trim()}")
    } catch (e: Exception) {
        mapOf("error" to (e.message ?: "install failed"))
    }

    /**
     * TVs announcing Wireless debugging (connect and, while its code screen is open, pairing) or
     * Network debugging, for [ms]. This TV's own announcements are marked "self".
     */
    fun discover(c: Context, ms: Long): List<Map<String, Any>> {
        val nsd = c.getSystemService(NsdManager::class.java)
        val mine = ownAddresses()
        val found = ArrayList<NsdServiceInfo>()
        val kinds = mapOf("_adb-tls-connect._tcp" to "connect", "_adb-tls-pairing._tcp" to "pairing", "_adb._tcp" to "network")
        val listeners = kinds.keys.map { type ->
            object : NsdManager.DiscoveryListener {
                override fun onServiceFound(info: NsdServiceInfo) = synchronized(found) { found.add(info); Unit }
                override fun onServiceLost(info: NsdServiceInfo) {}
                override fun onDiscoveryStarted(t: String) {}
                override fun onDiscoveryStopped(t: String) {}
                override fun onStartDiscoveryFailed(t: String, e: Int) {}
                override fun onStopDiscoveryFailed(t: String, e: Int) {}
            }.also { nsd.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, it) }
        }
        Thread.sleep(ms)
        listeners.forEach { try { nsd.stopServiceDiscovery(it) } catch (_: Exception) {} }
        // One at a time: older Android resolves a single service at once.
        val out = ArrayList<Map<String, Any>>()
        for (info in synchronized(found) { found.toList() }) {
            val done = CountDownLatch(1)
            var resolved: NsdServiceInfo? = null
            @Suppress("DEPRECATION")
            nsd.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(i: NsdServiceInfo, e: Int) = done.countDown()
                override fun onServiceResolved(i: NsdServiceInfo) { resolved = i; done.countDown() }
            })
            done.await(3, TimeUnit.SECONDS)
            val r = resolved ?: continue
            @Suppress("DEPRECATION")
            val host = (r.host as? Inet4Address)?.hostAddress ?: continue
            val type = r.serviceType.trim('.').removeSuffix(".local")
            val kind = kinds.entries.firstOrNull { type.startsWith(it.key) }?.value ?: continue
            out.add(mapOf("kind" to kind, "host" to host, "port" to r.port, "name" to r.serviceName, "self" to (host in mine)))
        }
        return out
    }

    private fun ownAddresses(): Set<String> = try {
        NetworkInterface.getNetworkInterfaces().toList().flatMap { n -> n.inetAddresses.toList().mapNotNull { (it as? Inet4Address)?.hostAddress } }.toSet()
    } catch (_: Exception) {
        emptySet()
    }

    /** This TV's address on the network, to show in "This TV". */
    fun ownAddress(): String? = ownAddresses().firstOrNull { it != "127.0.0.1" }
}
