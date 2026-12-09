package com.wirelessremote.wireless_remote

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the Flutter UI and exposes two native features to Dart:
 *  - a Bluetooth RFCOMM link to the PC agent ([RfcommLink])
 *  - hardware volume-key interception (so the phone volume buttons drive the PC)
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val METHODS = "wireless_remote/bt"
        private const val EVENTS = "wireless_remote/events"
        private const val PERMISSION_REQUEST = 4242
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    @Volatile
    private var interceptVolumeKeys = false

    private val adapter: BluetoothAdapter?
        get() = (getSystemService(BLUETOOTH_SERVICE) as BluetoothManager?)?.adapter

    private val link by lazy { RfcommLink(::emit) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, EVENTS).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })

        MethodChannel(messenger, METHODS).setMethodCallHandler { call, result ->
            when (call.method) {
                "ensurePermissions" -> ensurePermissions(result)
                "isEnabled" -> result.success(adapter?.isEnabled == true)
                "requestEnable" -> {
                    requestEnable()
                    result.success(null)
                }
                "openBluetoothSettings" -> {
                    startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                    result.success(null)
                }
                "bondedDevices" -> bondedDevices(result)
                "connect" -> {
                    val address = call.argument<String>("address")
                    val uuid = call.argument<String>("uuid")
                    val bt = adapter
                    if (address == null || uuid == null || bt == null) {
                        result.error("bad_args", "address/uuid missing or no Bluetooth adapter", null)
                    } else if (!hasConnectPermission()) {
                        result.error("permission", "Bluetooth permission not granted", null)
                    } else {
                        link.connect(bt, address, uuid) { ok, message ->
                            mainHandler.post {
                                if (ok) result.success(true) else result.error("connect_failed", message, null)
                            }
                        }
                    }
                }
                "disconnect" -> {
                    link.disconnect()
                    result.success(null)
                }
                "send" -> {
                    link.send(call.arguments as String)
                    result.success(null)
                }
                "setInterceptVolumeKeys" -> {
                    interceptVolumeKeys = call.arguments as Boolean
                    result.success(null)
                }
                "setKeepScreenOn" -> {
                    if (call.arguments as Boolean) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Sends an event map to Dart, always on the main thread. */
    private fun emit(event: Map<String, Any?>) {
        mainHandler.post { eventSink?.success(event) }
    }

    // ---------------------------------------------------------------- permissions

    private fun hasConnectPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun ensurePermissions(result: MethodChannel.Result) {
        if (hasConnectPermission()) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST) {
            pendingPermissionResult?.success(hasConnectPermission())
            pendingPermissionResult = null
        }
    }

    @SuppressLint("MissingPermission")
    private fun requestEnable() {
        if (hasConnectPermission()) {
            startActivity(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE))
        }
    }

    @SuppressLint("MissingPermission")
    private fun bondedDevices(result: MethodChannel.Result) {
        val bt = adapter
        if (bt == null || !hasConnectPermission()) {
            result.success(emptyList<Map<String, String>>())
            return
        }
        val devices = bt.bondedDevices.orEmpty().map {
            mapOf("name" to (it.name ?: it.address), "address" to it.address)
        }.sortedBy { it["name"]?.lowercase() }
        result.success(devices)
    }

    // ---------------------------------------------------------------- volume keys

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val isVolumeKey = event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
            event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN
        if (interceptVolumeKeys && isVolumeKey) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                val key = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "volume_up" else "volume_down"
                emit(mapOf("type" to "key", "key" to key, "repeat" to event.repeatCount))
            }
            return true // consume: the phone's own volume does not change
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        link.disconnect()
        super.onDestroy()
    }
}
