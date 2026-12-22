package com.example.projectm

import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.location.LocationManager
import android.os.Build
import android.provider.Settings
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.Priority
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var locationSettingsChannel: MethodChannel? = null
    private var pendingLocationResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        locationSettingsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "projectm/location_settings",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "requestEnableLocation") {
                    requestEnableLocation(result)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    private fun requestEnableLocation(result: MethodChannel.Result) {
        if (pendingLocationResult != null) {
            result.error("request_in_progress", "A location settings request is already open.", null)
            return
        }
        if (isFinishing || isDestroyed) {
            result.success(false)
            return
        }
        if (isLocationEnabled()) {
            result.success(true)
            return
        }

        pendingLocationResult = result
        val hasPlayServices = GoogleApiAvailability.getInstance()
            .isGooglePlayServicesAvailable(this) == ConnectionResult.SUCCESS
        if (!hasPlayServices) {
            openLocationSettings(result)
            return
        }

        val locationRequest = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 5000L)
            .build()
        val settingsRequest = LocationSettingsRequest.Builder()
            .addLocationRequest(locationRequest)
            .setAlwaysShow(true)
            .build()

        LocationServices.getSettingsClient(this)
            .checkLocationSettings(settingsRequest)
            .addOnSuccessListener {
                if (isCurrentRequest(result)) {
                    finishLocationRequest(isLocationEnabled())
                }
            }
            .addOnFailureListener { error ->
                if (!isCurrentRequest(result)) return@addOnFailureListener
                if (error is ResolvableApiException) {
                    try {
                        error.startResolutionForResult(this, LOCATION_SETTINGS_REQUEST)
                    } catch (_: IntentSender.SendIntentException) {
                        openLocationSettings(result)
                    }
                } else {
                    openLocationSettings(result)
                }
            }
    }

    private fun isCurrentRequest(result: MethodChannel.Result): Boolean =
        pendingLocationResult === result && !isFinishing && !isDestroyed

    private fun openLocationSettings(result: MethodChannel.Result) {
        if (!isCurrentRequest(result)) return
        try {
            startActivityForResult(
                Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS),
                LOCATION_SETTINGS_REQUEST,
            )
        } catch (_: Exception) {
            finishLocationRequest(isLocationEnabled())
        }
    }

    private fun isLocationEnabled(): Boolean {
        val manager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                manager.isLocationEnabled
            } else {
                manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun finishLocationRequest(enabled: Boolean) {
        val result = pendingLocationResult ?: return
        pendingLocationResult = null
        result.success(enabled)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == LOCATION_SETTINGS_REQUEST) {
            finishLocationRequest(isLocationEnabled())
        }
    }

    override fun onDestroy() {
        locationSettingsChannel?.setMethodCallHandler(null)
        locationSettingsChannel = null
        finishLocationRequest(false)
        super.onDestroy()
    }

    companion object {
        // Geolocator generates 16-bit request codes; keep this bridge outside that range.
        private const val LOCATION_SETTINGS_REQUEST = 0x4D470001
    }
}
