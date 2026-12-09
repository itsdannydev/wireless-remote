package com.wirelessremote.wireless_remote

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothSocket
import java.io.BufferedReader
import java.io.IOException
import java.io.InputStreamReader
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.Executors

/**
 * A single Bluetooth Classic RFCOMM connection carrying newline-delimited text.
 *
 * Events are reported through [emit] as maps:
 *   {type: "state", state: "connected" | "disconnected", message?}
 *   {type: "line", data: "<one received line>"}
 */
class RfcommLink(private val emit: (Map<String, Any?>) -> Unit) {
    private val writer = Executors.newSingleThreadExecutor()
    private val lock = Any()

    private var socket: BluetoothSocket? = null
    private var output: OutputStream? = null

    /** Incremented on every connect/disconnect so stale threads can tell they are stale. */
    @Volatile
    private var generation = 0

    @SuppressLint("MissingPermission")
    fun connect(
        adapter: BluetoothAdapter,
        address: String,
        uuid: String,
        done: (Boolean, String?) -> Unit,
    ) {
        disconnect(notify = false)
        val myGeneration = synchronized(lock) { ++generation }

        Thread({
            try {
                val device = adapter.getRemoteDevice(address)
                // Looks the PC agent up by service UUID (SDP), so no fixed channel is needed.
                val sock = device.createRfcommSocketToServiceRecord(UUID.fromString(uuid))
                sock.connect()
                synchronized(lock) {
                    if (generation != myGeneration) {
                        sock.close()
                        done(false, "Connection cancelled")
                        return@Thread
                    }
                    socket = sock
                    output = sock.outputStream
                }
                emit(mapOf("type" to "state", "state" to "connected"))
                done(true, null)
                readLoop(sock, myGeneration)
            } catch (e: Exception) {
                if (generation == myGeneration) {
                    closeSocket()
                    done(false, e.message ?: e.javaClass.simpleName)
                }
            }
        }, "rfcomm-connect").start()
    }

    private fun readLoop(sock: BluetoothSocket, myGeneration: Int) {
        var reason: String? = null
        try {
            val reader = BufferedReader(InputStreamReader(sock.inputStream, Charsets.UTF_8))
            while (true) {
                val line = reader.readLine() ?: break
                if (line.isNotBlank()) emit(mapOf("type" to "line", "data" to line))
            }
            reason = "PC closed the connection"
        } catch (e: IOException) {
            reason = e.message
        }
        if (generation == myGeneration) {
            closeSocket()
            emit(mapOf("type" to "state", "state" to "disconnected", "message" to reason))
        }
    }

    fun send(line: String) {
        val bytes = (line + "\n").toByteArray(Charsets.UTF_8)
        writer.execute {
            val out = synchronized(lock) { output } ?: return@execute
            try {
                out.write(bytes)
                out.flush()
            } catch (e: IOException) {
                // The read loop notices the broken socket and reports the disconnect.
                closeSocket()
            }
        }
    }

    fun disconnect(notify: Boolean = true) {
        val hadSocket = synchronized(lock) {
            generation++
            socket != null
        }
        closeSocket()
        if (notify && hadSocket) {
            emit(mapOf("type" to "state", "state" to "disconnected", "message" to null))
        }
    }

    private fun closeSocket() {
        synchronized(lock) {
            try {
                socket?.close()
            } catch (_: IOException) {
            }
            socket = null
            output = null
        }
    }
}
