package com.pcpulse.app

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Network helpers for discovery (channel "pcpulse/net"):
 * - a Wi-Fi multicast lock, without which many phones filter incoming broadcast replies;
 * - the directed broadcast addresses of the active IPv4 networks.
 */
class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pcpulse/net").setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    try {
                        if (multicastLock == null) {
                            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                            multicastLock = wifi.createMulticastLock("pcpulse-discovery").apply { setReferenceCounted(false) }
                        }
                        multicastLock?.acquire()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("multicast", e.message, null)
                    }
                }
                "releaseMulticastLock" -> {
                    try {
                        multicastLock?.takeIf { it.isHeld }?.release()
                    } catch (_: Exception) {
                    }
                    result.success(null)
                }
                "broadcastAddresses" -> {
                    val out = mutableListOf<String>()
                    try {
                        for (nif in NetworkInterface.getNetworkInterfaces()) {
                            if (!nif.isUp || nif.isLoopback) continue
                            for (ia in nif.interfaceAddresses) {
                                if (ia.address is Inet4Address) {
                                    ia.broadcast?.hostAddress?.let { out.add(it) }
                                }
                            }
                        }
                    } catch (_: Exception) {
                    }
                    result.success(out.distinct())
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        try {
            multicastLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        super.onDestroy()
    }
}
