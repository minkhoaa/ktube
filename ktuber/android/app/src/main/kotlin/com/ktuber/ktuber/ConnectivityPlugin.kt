package com.ktuber.ktuber

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

internal data class DefaultNetwork(
    val handle: Long? = null,
    val internet: Boolean = false,
    val validated: Boolean = false,
    val captive: Boolean = false,
)

internal class ConnectivityMonitor(
    private val observe: () -> DefaultNetwork,
    private val register: (notify: () -> Unit) -> (() -> Unit),
    private val post: (() -> Unit) -> Unit,
    private val elapsed: () -> Long,
) {
    private var revision = 0L
    private var instance: Any? = null
    private var unregister: (() -> Unit)? = null
    private var sink: ((Map<String, Any?>) -> Unit)? = null
    private var enabled = true

    fun listen(emit: (Map<String, Any?>) -> Unit) {
        if (sink != null) cancel()
        enabled = true
        sink = emit
        refresh()
    }

    fun cancel() {
        enabled = false
        instance = null
        sink = null
        val remove = unregister
        unregister = null
        runCatching { remove?.invoke() }
    }

    fun refresh(): Map<String, Any?> {
        if (enabled && unregister == null) {
            val token = Any()
            instance = token
            try {
                unregister = register {
                    post { if (instance === token) refresh() }
                }
            } catch (_: RuntimeException) {
                instance = null
            }
        }
        val network = runCatching(observe).getOrNull()
        val snapshot = mapOf(
            "networkHandle" to network?.handle,
            "hasDefaultNetwork" to (network?.handle != null),
            "hasInternetCapability" to (network?.internet == true),
            "validated" to (network?.validated == true),
            "captivePortal" to (network?.captive == true),
            "observationValid" to (network != null),
            "monitoringActive" to (unregister != null),
            "revision" to ++revision,
            "observedAtMs" to elapsed(),
        )
        sink?.invoke(snapshot)
        return snapshot
    }
}

class ConnectivityPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var channel: EventChannel
    private lateinit var control: MethodChannel
    private var monitor: ConnectivityMonitor? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val manager = binding.applicationContext.getSystemService(ConnectivityManager::class.java)
        monitor = ConnectivityMonitor(
            observe = {
                val service = checkNotNull(manager)
                val active = service.activeNetwork
                if (active == null) {
                    DefaultNetwork()
                } else {
                    val caps = checkNotNull(service.getNetworkCapabilities(active))
                    DefaultNetwork(
                        active.networkHandle,
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET),
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL),
                    )
                }
            },
            register = { notify ->
                val service = checkNotNull(manager)
                val observer = object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) = notify()
                    override fun onLost(network: Network) = notify()
                    override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = notify()
                }
                service.registerDefaultNetworkCallback(observer)
                return@ConnectivityMonitor { service.unregisterNetworkCallback(observer) }
            },
            post = { main.post(it) },
            elapsed = SystemClock::elapsedRealtime,
        )
        channel = EventChannel(binding.binaryMessenger, "ktuber/connectivity")
        channel.setStreamHandler(this)
        control = MethodChannel(binding.binaryMessenger, "ktuber/connectivity_control")
        control.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSnapshot", "refresh" -> result.success(monitor?.refresh())
                else -> result.notImplemented()
            }
        }
        refresh()
    }

    fun refresh() {
        monitor?.refresh()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        monitor?.listen(events::success)
    }

    override fun onCancel(arguments: Any?) {
        monitor?.cancel()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        onCancel(null)
        monitor = null
        main.removeCallbacksAndMessages(null)
        channel.setStreamHandler(null)
        control.setMethodCallHandler(null)
    }
}
