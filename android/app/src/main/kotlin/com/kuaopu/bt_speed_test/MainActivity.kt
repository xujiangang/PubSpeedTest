package com.kuaopu.bt_speed_test

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

@SuppressLint("MissingPermission")
class MainActivity : FlutterActivity(), MethodChannel.MethodCallHandler {

    companion object {
        private const val METHOD_CHANNEL = "com.kuaopu.btspeedtest/spp"
        private const val EVENT_CHANNEL = "com.kuaopu.btspeedtest/spp_events"
        private val SPP_UUID: UUID = UUID.fromString("00008877-0000-1000-8000-00805f9b34fb")
        private const val SPP_SCN = 1
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private val adapter: BluetoothAdapter?
        get() = (getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    @Volatile
    private var socket: BluetoothSocket? = null

    @Volatile
    private var connectingSocket: BluetoothSocket? = null

    @Volatile
    private var closing = false

    @Volatile
    private var connectGeneration = 0L

    private var connectThread: Thread? = null
    private var readerThread: Thread? = null
    private var sendExecutor: ExecutorService? = null
    private var receiverRegistered = false

    private val discoveryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                BluetoothDevice.ACTION_FOUND -> {
                    val device = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    } ?: return
                    if (isClassicOrDual(device)) {
                        emitDevice(device)
                    }
                }
                BluetoothAdapter.ACTION_DISCOVERY_FINISHED -> {
                    emitEvent(mapOf("type" to "scanFinished"))
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler(this)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
        registerDiscoveryReceiver()
    }

    private fun registerDiscoveryReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter(BluetoothDevice.ACTION_FOUND).apply {
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(discoveryReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(discoveryReceiver, filter)
        }
        receiverRegistered = true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startScan" -> startScan(result)
            "stopScan" -> {
                try {
                    if (adapter?.isDiscovering == true) adapter?.cancelDiscovery()
                } catch (_: SecurityException) {
                }
                result.success(true)
            }
            "connect" -> {
                val address = call.argument<String>("address")
                if (address.isNullOrEmpty()) {
                    result.error("INVALID_ARG", "address required", null)
                } else {
                    connect(address)
                    result.success(true)
                }
            }
            "disconnect" -> {
                disconnect(silent = false)
                result.success(true)
            }
            "write" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("INVALID_ARG", "bytes required", null)
                } else {
                    writeBytes(bytes, result)
                }
            }
            "flush" -> {
                val exec = sendExecutor
                val s = socket
                if (exec == null || s == null || !s.isConnected) {
                    result.success(false)
                } else {
                    exec.execute {
                        try {
                            s.outputStream.flush()
                            mainHandler.post { result.success(true) }
                        } catch (_: IOException) {
                            mainHandler.post { result.success(false) }
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun isClassicOrDual(device: BluetoothDevice): Boolean {
        return try {
            val t = device.type
            t == BluetoothDevice.DEVICE_TYPE_CLASSIC || t == BluetoothDevice.DEVICE_TYPE_DUAL
        } catch (_: SecurityException) {
            false
        }
    }

    private fun startScan(result: MethodChannel.Result) {
        val a = adapter
        if (a == null) {
            emitLog("设备不支持经典蓝牙")
            result.success(false)
            return
        }
        if (!a.isEnabled) {
            emitLog("请先开启手机蓝牙")
            result.success(false)
            return
        }
        try {
            if (a.isDiscovering) a.cancelDiscovery()
            a.bondedDevices?.forEach { bonded ->
                if (isClassicOrDual(bonded)) {
                    emitDevice(bonded)
                }
            }
            val ok = a.startDiscovery()
            if (!ok) {
                emitLog("startDiscovery 返回 false，请检查定位开关与蓝牙权限")
            }
            result.success(ok)
        } catch (e: SecurityException) {
            emitLog("经典蓝牙扫描失败：${e.message}")
            result.success(false)
        }
    }

    private fun connect(address: String) {
        disconnect(silent = true)
        val gen = ++connectGeneration
        closing = false
        sendExecutor = Executors.newSingleThreadExecutor()

        val a = adapter
        if (a == null || !a.isEnabled) {
            emitLog("蓝牙未开启，无法连接")
            emitState(0)
            return
        }

        val device = try {
            a.getRemoteDevice(address)
        } catch (e: Exception) {
            emitLog("无效地址：$address")
            emitState(0)
            return
        }

        emitLog("连接 SPP（RFCOMM）：${device.name ?: address}（$address）")
        emitState(1)

        connectThread = Thread {
            try {
                if (a.isDiscovering) {
                    a.cancelDiscovery()
                    Thread.sleep(1000)
                } else {
                    Thread.sleep(500)
                }
            } catch (_: InterruptedException) {
                return@Thread
            }

            if (closing || gen != connectGeneration) return@Thread

            val established = tryEstablishConnection(device, gen)
            connectingSocket = null

            if (closing || gen != connectGeneration) {
                try {
                    established?.close()
                } catch (_: IOException) {
                }
                return@Thread
            }

            if (established == null) {
                emitLog("SPP 连接失败（UUID=$SPP_UUID 与 SCN=$SPP_SCN 均未建链）")
                emitState(0)
                return@Thread
            }

            socket = established
            emitLog("SPP 已连接")
            emitState(2)
            startReader(established, gen)
        }.also { it.start() }
    }

    private fun tryEstablishConnection(device: BluetoothDevice, gen: Long): BluetoothSocket? {
        tryConnectByUuid(device, SPP_UUID, secure = true, gen = gen)?.let { return it }
        if (!cooldown(300, gen)) return null

        tryConnectByChannel(device, SPP_SCN, secure = true, gen = gen)?.let { return it }
        if (!cooldown(300, gen)) return null

        tryConnectByUuid(device, SPP_UUID, secure = false, gen = gen)?.let { return it }
        if (!cooldown(300, gen)) return null

        tryConnectByChannel(device, SPP_SCN, secure = false, gen = gen)?.let { return it }
        return null
    }

    private fun cooldown(ms: Long, gen: Long): Boolean {
        if (closing || gen != connectGeneration) return false
        return try {
            Thread.sleep(ms)
            !closing && gen == connectGeneration
        } catch (_: InterruptedException) {
            false
        }
    }

    private fun tryConnectByUuid(device: BluetoothDevice, uuid: UUID, secure: Boolean, gen: Long): BluetoothSocket? {
        if (closing || gen != connectGeneration) return null
        val mode = if (secure) "安全" else "非安全"
        emitLog("尝试 SPP（$mode UUID=$uuid）...")
        var s: BluetoothSocket? = null
        return try {
            s = if (secure) {
                device.createRfcommSocketToServiceRecord(uuid)
            } else {
                device.createInsecureRfcommSocketToServiceRecord(uuid)
            }
            connectingSocket = s
            s.connect()
            connectingSocket = null
            emitLog("SPP（$mode UUID=$uuid）建链成功")
            s
        } catch (e: Exception) {
            emitLog("SPP（$mode UUID=$uuid）失败：${e.message}")
            try { s?.close() } catch (_: IOException) {}
            connectingSocket = null
            null
        }
    }

    private fun tryConnectByChannel(device: BluetoothDevice, channel: Int, secure: Boolean, gen: Long): BluetoothSocket? {
        if (closing || gen != connectGeneration) return null
        val methodName = if (secure) "createRfcommSocket" else "createInsecureRfcommSocket"
        val mode = if (secure) "安全" else "非安全"
        emitLog("尝试 SPP（$mode 反射 SCN=$channel）...")
        var s: BluetoothSocket? = null
        return try {
            val method = device.javaClass.getMethod(methodName, Int::class.javaPrimitiveType)
            s = method.invoke(device, channel) as? BluetoothSocket ?: return null
            connectingSocket = s
            s.connect()
            connectingSocket = null
            emitLog("SPP（$mode 反射 SCN=$channel）建链成功")
            s
        } catch (e: Exception) {
            val msg = e.cause?.message ?: e.message
            emitLog("SPP（$mode 反射 SCN=$channel）失败：$msg")
            try { s?.close() } catch (_: IOException) {}
            connectingSocket = null
            null
        }
    }

    private fun startReader(s: BluetoothSocket, gen: Long) {
        readerThread = Thread {
            val input: InputStream? = try {
                s.inputStream
            } catch (e: IOException) {
                emitLog("获取输入流失败：${e.message}")
                null
            }
            if (input != null) {
                val buf = ByteArray(4096)
                try {
                    while (!closing && gen == connectGeneration && s.isConnected) {
                        val n = input.read(buf)
                        if (n < 0) break
                        if (n > 0) {
                            val chunk = buf.copyOf(n)
                            mainHandler.post {
                                eventSink?.success(mapOf("type" to "data", "bytes" to chunk))
                            }
                        }
                    }
                } catch (_: IOException) {
                }
            }
            if (!closing && gen == connectGeneration) {
                emitLog("SPP 输入流关闭，连接断开")
                disconnect(silent = true)
                emitState(0)
            }
        }.also { it.start() }
    }

    private fun writeBytes(bytes: ByteArray, result: MethodChannel.Result) {
        val s = socket
        val exec = sendExecutor
        if (closing || s == null || !s.isConnected || exec == null) {
            result.error("NOT_CONNECTED", "SPP not connected", null)
            return
        }
        try {
            exec.execute {
                if (closing || !s.isConnected) {
                    mainHandler.post { result.error("NOT_CONNECTED", "SPP closed", null) }
                    return@execute
                }
                try {
                    val output: OutputStream = s.outputStream
                    output.write(bytes)
                    mainHandler.post { result.success(true) }
                } catch (e: IOException) {
                    mainHandler.post { result.error("WRITE_ERROR", e.message, null) }
                }
            }
        } catch (e: Exception) {
            result.error("EXEC_ERROR", e.message, null)
        }
    }

    private fun disconnect(silent: Boolean) {
        closing = true
        connectGeneration++
        connectThread?.interrupt()
        readerThread?.interrupt()
        try { connectingSocket?.close() } catch (_: IOException) {}
        connectingSocket = null
        val s = socket
        socket = null
        try { s?.inputStream?.close() } catch (_: IOException) {}
        try { s?.outputStream?.close() } catch (_: IOException) {}
        try { s?.close() } catch (_: IOException) {}
        sendExecutor?.shutdownNow()
        sendExecutor = null
        connectThread = null
        readerThread = null
        if (!silent) {
            emitState(0)
            emitLog("SPP 已断开")
        }
    }

    private fun emitDevice(device: BluetoothDevice) {
        val name = try { device.name ?: "未知" } catch (_: SecurityException) { "未知" }
        val type = try { device.type } catch (_: SecurityException) { 0 }
        val bonded = try { device.bondState == BluetoothDevice.BOND_BONDED } catch (_: SecurityException) { false }
        emitEvent(
            mapOf(
                "type" to "device",
                "name" to name,
                "address" to device.address,
                "deviceType" to type,
                "bonded" to bonded,
            ),
        )
    }

    private fun emitState(state: Int) {
        emitEvent(mapOf("type" to "state", "state" to state))
    }

    private fun emitLog(msg: String) {
        emitEvent(mapOf("type" to "log", "msg" to msg))
    }

    private fun emitEvent(map: Map<String, Any>) {
        mainHandler.post { eventSink?.success(map) }
    }

    override fun onDestroy() {
        disconnect(silent = true)
        if (receiverRegistered) {
            try { unregisterReceiver(discoveryReceiver) } catch (_: IllegalArgumentException) {}
            receiverRegistered = false
        }
        super.onDestroy()
    }
}