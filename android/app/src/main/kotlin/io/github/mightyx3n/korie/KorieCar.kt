package io.github.mightyx3n.korie

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.stadiamaps.ferrostar.core.AndroidTtsObserver
import com.stadiamaps.ferrostar.core.FerrostarCore
import com.stadiamaps.ferrostar.core.NavigationState
import com.stadiamaps.ferrostar.core.http.OkHttpClientProvider.Companion.toOkHttpClientProvider
import com.stadiamaps.ferrostar.core.location.NavigationLocationProviding
import com.stadiamaps.ferrostar.core.location.toUserLocation
import com.stadiamaps.ferrostar.core.service.FerrostarForegroundServiceManager
import com.stadiamaps.ferrostar.core.service.ForegroundNotificationBuilder
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import uniffi.ferrostar.CourseFiltering
import uniffi.ferrostar.GeographicCoordinate
import uniffi.ferrostar.NavigationControllerConfig
import uniffi.ferrostar.Route
import uniffi.ferrostar.RouteDeviation
import uniffi.ferrostar.RouteDeviationTracking
import uniffi.ferrostar.TripState
import uniffi.ferrostar.UserLocation
import uniffi.ferrostar.Waypoint
import uniffi.ferrostar.WaypointAdvanceMode
import uniffi.ferrostar.WaypointKind
import uniffi.ferrostar.WellKnownRouteProvider
import uniffi.ferrostar.stepAdvanceDistanceEntryAndExit
import uniffi.ferrostar.stepAdvanceDistanceToEndOfStep

/**
 * Korie in a car: where the car is (for the map behind Home) and turn-by-turn navigation.
 *
 * Navigation is Ferrostar (BSD-3-Clause, github.com/stadiamaps/ferrostar) with routes from the
 * public Valhalla server of FOSSGIS (valhalla1.openstreetmap.de, OpenStreetMap data; at most one
 * request a second, which one car never comes near). Android's own location (GPS), no Google
 * services, so it works on plain Android car boxes.
 *
 * Channel korie/car. Flutter asks: info, locationStart, locationStop, route, start, end, voice.
 * Korie tells Flutter: location {lat, lon, speed, bearing, accuracy}, nav {...} (see [navMap]).
 */
class KorieCar(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "korie/car")
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(Dispatchers.IO)
    private val prefs = context.getSharedPreferences("korie.car", Context.MODE_PRIVATE)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> result.success(info())
                "snapshot" -> snapshot(call.argument<Double>("lat") ?: 0.0, call.argument<Double>("lon") ?: 0.0,
                    call.argument<Int>("width") ?: 192, call.argument<Int>("height") ?: 128,
                    call.argument<Double>("zoom") ?: 14.8, call.argument<String>("style") ?: "", result)
                "config" -> { call.argument<String>("valhalla")?.let { if (core == null) valhalla = it }; result.success(true) }
                "locationStart" -> result.success(startLocation())
                "locationStop" -> { stopLocation(); result.success(true) }
                "route" -> route(call.argument<Double>("lat") ?: 0.0, call.argument<Double>("lon") ?: 0.0, result)
                "start" -> result.success(start(call.argument<Int>("index") ?: 0, call.argument<String>("name") ?: ""))
                "end" -> { end(); result.success(true) }
                "voice" -> { voiceOn = call.arguments as? Boolean ?: true; tts?.setMuted(!voiceOn); result.success(true) }
                else -> result.notImplemented()
            }
        }
    }

    // ------------------------------------------------------------------ is this a car?

    /**
     * What the device is: a car head unit or box has GPS (TVs and TV boxes have none). [drove] is
     * set once Korie has seen this device move at driving speed, for a box that does not say it has
     * GPS but still gets positions from one.
     */
    private fun info(): Map<String, Any> = mapOf(
        "gps" to context.packageManager.hasSystemFeature(PackageManager.FEATURE_LOCATION_GPS),
        "touch" to context.packageManager.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN),
        "drove" to prefs.getBoolean("drove", false),
        "navigation" to (Build.VERSION.SDK_INT >= 25),
    )

    // ------------------------------------------------------------------ where the car is

    private val lm get() = context.getSystemService(LocationManager::class.java)
    private var listening = false
    private var last: Location? = null
    private var fastSince = 0L

    private val listener = LocationListener { l -> onLocation(l) }

    private fun allowed() = context.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        context.checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    /** Starts sending positions (GPS once a second; Wi-Fi as well where there is one). */
    private fun startLocation(): Boolean {
        if (!allowed()) return false
        if (listening) { last?.let { send(it) }; return true }
        val m = lm ?: return false
        var any = false
        for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            try {
                if (!m.allProviders.contains(p)) continue
                m.requestLocationUpdates(p, 1000L, 0f, listener, Looper.getMainLooper())
                any = true
            } catch (e: Exception) {
                android.util.Log.w("korie", "car: location $p: $e")
            }
        }
        listening = any
        // The last known place at once, so the map does not wait for the first fix.
        try {
            val known = m.getProviders(true).mapNotNull { runCatching { m.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
            known?.let { onLocation(it) }
        } catch (_: SecurityException) {}
        return any
    }

    private fun stopLocation() {
        if (!listening) return
        try { lm?.removeUpdates(listener) } catch (_: Exception) {}
        listening = false
    }

    private fun onLocation(l: Location) {
        // Wi-Fi positions are rough: not when a GPS position from the last 10 seconds is better.
        val prev = last
        if (prev != null && l.provider == LocationManager.NETWORK_PROVIDER && prev.provider == LocationManager.GPS_PROVIDER &&
            l.time - prev.time < 10_000 && l.accuracy > prev.accuracy) return
        last = l
        // Driving: over 20 km/h for 5 seconds.
        if (l.hasSpeed() && l.speed > 5.5f) {
            if (fastSince == 0L) fastSince = l.time
            if (l.time - fastSince > 5_000 && !prefs.getBoolean("drove", false)) prefs.edit().putBoolean("drove", true).apply()
        } else {
            fastSince = 0L
        }
        send(l)
    }

    private fun send(l: Location) {
        // While navigating, the position on the route is shown instead (see nav).
        if (core?.state?.value?.tripState is TripState.Navigating) return
        val m = mapOf(
            "lat" to l.latitude, "lon" to l.longitude,
            "speed" to (if (l.hasSpeed()) l.speed.toDouble() else 0.0),
            "bearing" to (if (l.hasBearing()) l.bearing.toDouble() else -1.0),
            "accuracy" to l.accuracy.toDouble(),
        )
        main.post { channel.invokeMethod("location", m) }
    }

    // ------------------------------------------------------------------ pictures of places

    private val snapshotters = mutableSetOf<org.maplibre.android.snapshotter.MapSnapshotter>()

    /**
     * A small picture of the map around a place (Maps' results), drawn by MapLibre itself with the
     * map's own style, off screen. PNG bytes, or null.
     */
    private fun snapshot(lat: Double, lon: Double, w: Int, h: Int, zoom: Double, style: String, result: MethodChannel.Result) {
        try {
            org.maplibre.android.MapLibre.getInstance(context)
            val opts = org.maplibre.android.snapshotter.MapSnapshotter.Options(w, h)
                .withStyleBuilder(org.maplibre.android.maps.Style.Builder().fromUri(style))
                .withCameraPosition(org.maplibre.android.camera.CameraPosition.Builder()
                    .target(org.maplibre.android.geometry.LatLng(lat, lon)).zoom(zoom).build())
                .withPixelRatio(context.resources.displayMetrics.density)
                .withLogo(false)
                .withAttribution(false)
            val s = org.maplibre.android.snapshotter.MapSnapshotter(context, opts)
            snapshotters.add(s)
            s.start({ snap ->
                val out = java.io.ByteArrayOutputStream()
                snap.bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
                snapshotters.remove(s)
                result.success(out.toByteArray())
            }, { err ->
                android.util.Log.w("korie", "car: snapshot: $err")
                snapshotters.remove(s)
                result.success(null)
            })
        } catch (e: Exception) {
            android.util.Log.w("korie", "car: snapshot: $e")
            result.success(null)
        }
    }

    // ------------------------------------------------------------------ navigation

    private var core: FerrostarCore? = null
    private var tts: AndroidTtsObserver? = null
    private var voiceOn = true
    private var routes: List<Route> = emptyList()
    private var watch: Job? = null
    private var destination = ""
    private var valhalla = VALHALLA

    private fun core(): FerrostarCore {
        core?.let { return it }
        val http = OkHttpClient.Builder().callTimeout(Duration.ofSeconds(20)).build().toOkHttpClientProvider()
        val options = """{"units":"kilometers","language":"en-US"}"""
        val config = NavigationControllerConfig(
            WaypointAdvanceMode.WaypointWithinRange(100.0),
            stepAdvanceDistanceEntryAndExit(30u, 5u, 32u),
            stepAdvanceDistanceToEndOfStep(30u, 32u),
            RouteDeviationTracking.StaticThreshold(25u, 50.0),
            CourseFiltering.SNAP_TO_ROUTE,
        )
        val c = FerrostarCore(
            wellKnownRouteProvider = WellKnownRouteProvider.Valhalla(valhalla, "auto", options),
            httpClient = http,
            locationProvider = GpsLocationProvider(context),
            navigationControllerConfig = config,
            foregroundServiceManager = FerrostarForegroundServiceManager(context, Notice(context)),
        )
        val t = AndroidTtsObserver(context)
        t.start()
        t.setMuted(!voiceOn)
        c.spokenInstructionObserver = t
        tts = t
        core = c
        return c
    }

    /** Routes from here to [lat],[lon]: {routes: [{distance, duration, geometry, via}]} or {error}. */
    private fun route(lat: Double, lon: Double, result: MethodChannel.Result) {
        scope.launch {
            val out: Map<String, Any> = try {
                val here = (last ?: lm?.let { m ->
                    m.getProviders(true).mapNotNull { runCatching { m.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
                }) ?: throw IllegalStateException("Korie doesn't know where you are yet")
                val r = core().getRoutes(here.toUserLocation(), listOf(Waypoint(GeographicCoordinate(lat, lon), WaypointKind.BREAK)))
                routes = r
                mapOf("routes" to r.map { routeMap(it) })
            } catch (e: Throwable) {
                android.util.Log.w("korie", "car: route: $e")
                mapOf("error" to (e.message ?: "$e"))
            }
            withContext(Dispatchers.Main) { result.success(out) }
        }
    }

    private fun routeMap(r: Route): Map<String, Any> {
        // "Via Rantzausgade and Åboulevard": the two roads the route follows longest, in order.
        val long = r.steps.filter { !it.roadName.isNullOrBlank() }.groupBy { it.roadName!! }
            .mapValues { e -> e.value.sumOf { it.distance } }.entries.sortedByDescending { it.value }.take(2).map { it.key }
        val via = r.steps.mapNotNull { it.roadName }.distinct().filter { it in long }
        return mapOf(
            "distance" to r.distance,
            "duration" to r.steps.sumOf { it.duration },
            "geometry" to flat(r.geometry),
            "via" to via,
        )
    }

    private fun flat(g: List<GeographicCoordinate>): DoubleArray {
        val a = DoubleArray(g.size * 2)
        for ((i, c) in g.withIndex()) { a[2 * i] = c.lng; a[2 * i + 1] = c.lat }
        return a
    }

    private fun start(index: Int, name: String): Boolean {
        val route = routes.getOrNull(index) ?: return false
        if (Build.VERSION.SDK_INT < 25) return false
        destination = name
        val c = core()
        c.startNavigation(route)
        watch?.cancel()
        watch = scope.launch {
            c.state.collect { s -> val m = navMap(s); main.post { channel.invokeMethod("nav", m) } }
        }
        return true
    }

    private fun end() {
        watch?.cancel()
        watch = null
        core?.stopNavigation()
        main.post { channel.invokeMethod("nav", mapOf("active" to false)) }
        last?.let { send(it) }
    }

    /**
     * What the screen shows while navigating:
     *  - next: the turn coming up (its instruction, type and direction, and how far it is);
     *  - then: the turn after it, and how far after;
     *  - left: distance and time to the destination; geometry: the route still ahead;
     *  - at: where the car is on the route; arrived when done; rerouting while a new route loads.
     */
    private fun navMap(s: NavigationState): Map<String, Any?> {
        val t = s.tripState
        return when (t) {
            is TripState.Navigating -> {
                val steps = t.remainingSteps
                val next = steps.getOrNull(1)
                val then = steps.getOrNull(2)
                val here = t.snappedUserLocation
                // The route still ahead: from the car along the current step, then every later step.
                val ahead = ArrayList<GeographicCoordinate>()
                ahead.add(here.coordinates)
                val cur = steps.firstOrNull()
                if (cur != null) {
                    val from = ((t.currentStepGeometryIndex ?: 0u).toInt() + 1).coerceAtMost(cur.geometry.size)
                    ahead.addAll(cur.geometry.subList(from, cur.geometry.size))
                }
                for (st in steps.drop(1)) ahead.addAll(st.geometry)
                val vi = t.visualInstruction?.primaryContent
                mapOf(
                    "active" to true,
                    "destination" to destination,
                    "next" to (next?.instruction?.trimEnd('.') ?: vi?.text ?: ""),
                    "nextType" to (vi?.maneuverType?.name ?: ""),
                    "nextModifier" to (vi?.maneuverModifier?.name ?: ""),
                    "nextIn" to t.progress.distanceToNextManeuver,
                    // A step's banner describes the turn at its end, so the turn after next is on [next].
                    "thenType" to (next?.visualInstructions?.firstOrNull()?.primaryContent?.maneuverType?.name ?: ""),
                    "thenModifier" to (next?.visualInstructions?.firstOrNull()?.primaryContent?.maneuverModifier?.name ?: ""),
                    "thenIn" to (next?.distance ?: 0.0),
                    "hasThen" to (then != null),
                    "distanceLeft" to t.progress.distanceRemaining,
                    "timeLeft" to t.progress.durationRemaining,
                    "lat" to here.coordinates.lat,
                    "lon" to here.coordinates.lng,
                    "speed" to (here.speed?.value ?: 0.0),
                    "geometry" to flat(ahead),
                    "rerouting" to (s.isCalculatingNewRoute || t.deviation is RouteDeviation.Deviation),
                )
            }
            is TripState.Complete -> mapOf("active" to true, "arrived" to true, "destination" to destination)
            else -> mapOf("active" to false)
        }
    }

    /**
     * Where the car is, for navigation: the GPS itself (and Wi-Fi when there is no GPS fix), every
     * second. Ferrostar's own provider asks Android's "fused" provider for low-power positions,
     * which on plain Android (car boxes without Google services) never turns the GPS on.
     */
    private class GpsLocationProvider(private val context: Context) : NavigationLocationProviding {
        private val lm get() = context.getSystemService(LocationManager::class.java)

        @android.annotation.SuppressLint("MissingPermission")
        override suspend fun lastLocation(): Location? {
            val m = lm ?: return null
            return m.getProviders(true).mapNotNull { runCatching { m.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
        }

        @android.annotation.SuppressLint("MissingPermission")
        override fun locationUpdates(intervalMillis: Long): Flow<Location> = callbackFlow {
            val m = lm
            var lastGps = 0L
            val listener = LocationListener { l ->
                if (l.provider == LocationManager.GPS_PROVIDER) lastGps = l.time
                // Wi-Fi only while the GPS has had nothing for 10 seconds.
                if (l.provider != LocationManager.GPS_PROVIDER && l.time - lastGps < 10_000) return@LocationListener
                trySend(l)
            }
            if (m != null) {
                for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
                    try {
                        if (m.allProviders.contains(p)) m.requestLocationUpdates(p, intervalMillis, 0f, listener, Looper.getMainLooper())
                    } catch (e: Exception) {
                        android.util.Log.w("korie", "car: navigation location $p: $e")
                    }
                }
                lastLocation()?.let { trySend(it) }
            }
            awaitClose { try { m?.removeUpdates(listener) } catch (_: Exception) {} }
        }
    }

    /** The notification Android asks for while Korie navigates in the background. */
    private class Notice(context: Context) : ForegroundNotificationBuilder(context) {
        override fun build(tripState: TripState?): Notification {
            val id = channelId ?: "ferrostar_navigation"
            val nm = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26 && nm?.getNotificationChannel(id) == null) {
                nm?.createNotificationChannel(NotificationChannel(id, "Navigation", NotificationManager.IMPORTANCE_LOW))
            }
            val text = (tripState as? TripState.Navigating)?.remainingSteps?.getOrNull(1)?.instruction ?: "Navigating"
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, id) else @Suppress("DEPRECATION") Notification.Builder(context)
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Korie")
                .setContentText(text)
                .setContentIntent(openPendingIntent)
                .setOngoing(true)
                .build()
        }
    }

    companion object {
        const val VALHALLA = "https://valhalla1.openstreetmap.de/route"
    }
}
