package com.revline.revline

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

/**
 * Keeps Wi-Fi OBD adapters reachable.
 *
 * An adapter's hotspot has no internet, so Android marks that Wi-Fi as
 * "no internet" and sends new connections over mobile data instead, where
 * 192.168.0.10 does not exist. Binding the app to the Wi-Fi network while
 * the adapter is in use routes Revline's sockets (dart:io included) over
 * it. MethodChannel "revline/net": wifiInfo, bindWifi, unbindWifi.
 */
class NetBridge(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private var bound: Network? = null

    init {
        MethodChannel(messenger, "revline/net").setMethodCallHandler(this)
    }

    private fun wifi(): Network? {
        @Suppress("DEPRECATION")
        return cm.allNetworks.firstOrNull { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "wifiInfo" -> {
                    val net = wifi()
                    if (net == null) {
                        result.success(mapOf("connected" to false))
                        return
                    }
                    val caps = cm.getNetworkCapabilities(net)
                    val lp = cm.getLinkProperties(net)
                    val gateway = lp?.routes?.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address }?.gateway?.hostAddress
                    val addresses = lp?.linkAddresses?.mapNotNull { (it.address as? Inet4Address)?.hostAddress } ?: emptyList()
                    result.success(
                        mapOf(
                            "connected" to true,
                            "internet" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true),
                            "gateway" to gateway,
                            "addresses" to addresses,
                            "bound" to (bound != null),
                        )
                    )
                }
                "bindWifi" -> {
                    val net = wifi()
                    if (net == null) {
                        result.success(false)
                        return
                    }
                    val ok = cm.bindProcessToNetwork(net)
                    if (ok) bound = net
                    result.success(ok)
                }
                "unbindWifi" -> {
                    cm.bindProcessToNetwork(null)
                    bound = null
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("net", e.message ?: e.toString(), null)
        }
    }
}
