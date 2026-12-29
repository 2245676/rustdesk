package com.carriez.flutter_hbb

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import ffi.FFI

@RequiresApi(Build.VERSION_CODES.N)
internal fun observeDefaultRoute(context: Context): (() -> Unit)? {
    val manager = context.getSystemService(ConnectivityManager::class.java) ?: return null
    val callback = object : ConnectivityManager.NetworkCallback() {
        private var previous: Network? = null

        override fun onAvailable(network: Network) {
            val old = previous
            previous = network
            if (old != null && old != network) FFI.defaultNetworkChanged()
        }
    }
    try {
        manager.registerDefaultNetworkCallback(callback)
    } catch (e: RuntimeException) {
        Log.w("XNRemote", "Network observer unavailable", e)
        return null
    }
    return {
        try {
            manager.unregisterNetworkCallback(callback)
        } catch (e: IllegalArgumentException) {
            Log.w("XNRemote", "Network observer already removed", e)
        }
    }
}
