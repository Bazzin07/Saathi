package com.saathi.winter.saathi_mobile

import android.Manifest
import android.content.pm.PackageManager
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import kotlin.math.round

/** Resolves a city name from an explicit foreground approximate-location request. */
internal class ForegroundLocality(
    private val activity: MainActivity,
    private val visible: () -> Boolean,
) {
    private val handler = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var awaitingPermission = false
    private var signal: CancellationSignal? = null
    private val timeout = Runnable { finish(null) }

    // Forward-geocode the locality, never pass a handset fix to search or the model.
    @Suppress("DEPRECATION")
    fun resolve(name: String?, result: MethodChannel.Result) {
        if (name == null || name.length !in 2..60 || !visible() || !Geocoder.isPresent()) {
            result.success(null)
            return
        }
        val geocoder = Geocoder(activity, Locale("en", "IN"))
        Thread {
            val place = runCatching {
                val match = geocoder.getFromLocationName("$name, India", 5).orEmpty()
                    .firstOrNull { it.countryCode == "IN" && it.hasLatitude() && it.hasLongitude() &&
                        (it.locality != null || it.subAdminArea != null) }
                match?.let {
                    val label = it.locality ?: it.subAdminArea
                    mapOf("city" to label, "lat" to round(it.latitude * 100) / 100,
                        "lon" to round(it.longitude * 100) / 100)
                }
            }.getOrNull()
            activity.runOnUiThread { result.success(place.takeIf { visible() }) }
        }.start()
    }

    fun request(result: MethodChannel.Result) {
        if (!visible() || pending != null) {
            result.success(null)
            return
        }
        pending = result
        if (activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            != PackageManager.PERMISSION_GRANTED) {
            awaitingPermission = true
            activity.requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), PERMISSION)
        } else locate()
    }

    fun permissionResult(code: Int, grants: IntArray): Boolean {
        if (code != PERMISSION) return false
        if (awaitingPermission) {
            awaitingPermission = false
            if (grants.firstOrNull() != PackageManager.PERMISSION_GRANTED) finish(null)
            else if (visible()) locate()
        }
        return true
    }

    fun resume() {
        if (pending != null && !awaitingPermission && signal == null) locate()
    }

    fun pause() {
        if (!awaitingPermission) finish(null)
    }

    fun cancel() = finish(null)

    @Suppress("MissingPermission", "DEPRECATION")
    private fun locate() {
        if (!visible() || !Geocoder.isPresent() ||
            activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
            != PackageManager.PERMISSION_GRANTED) {
            finish(null)
            return
        }
        val operation = CancellationSignal()
        signal = operation
        handler.postDelayed(timeout, 6500)
        try {
            val manager = activity.getSystemService(LocationManager::class.java)
            if (manager == null || !manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                finish(null)
                return
            }
            if (Build.VERSION.SDK_INT >= 30) {
                manager.getCurrentLocation(LocationManager.NETWORK_PROVIDER, operation, activity.mainExecutor) {
                    geocode(it, operation)
                }
            } else {
                val cached = manager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                val age = cached?.let { SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos }
                geocode(cached?.takeIf { age != null && age in 0..300_000_000_000L }, operation)
            }
        } catch (_: RuntimeException) {
            finish(null)
        }
    }

    @Suppress("DEPRECATION")
    private fun geocode(location: Location?, operation: CancellationSignal) {
        if (signal !== operation) return
        if (location == null || !visible()) {
            finish(null)
            return
        }
        val latitude = round(location.latitude * 100) / 100
        val longitude = round(location.longitude * 100) / 100
        val geocoder = Geocoder(activity, Locale("en", "IN"))
        val complete: (List<Address>) -> Unit = { addresses ->
            handler.post {
                if (signal === operation) {
                    val address = addresses.firstOrNull()
                    val locality = if (address?.countryCode == "IN")
                        address.locality ?: address.subAdminArea else null
                    finish(locality)
                }
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            runCatching { geocoder.getFromLocation(latitude, longitude, 1, Geocoder.GeocodeListener { complete(it) }) }
                .onFailure { finish(null) }
        } else {
            Thread {
                complete(runCatching { geocoder.getFromLocation(latitude, longitude, 1).orEmpty() }
                    .getOrDefault(emptyList()))
            }.start()
        }
    }

    private fun finish(value: String?) {
        val result = pending ?: return
        pending = null
        awaitingPermission = false
        handler.removeCallbacks(timeout)
        val operation = signal
        signal = null
        operation?.cancel()
        result.success(value.takeIf { visible() })
    }

    private companion object {
        const val PERMISSION = 4723
    }
}
