package com.revline.revline

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.hoho.android.usbserial.driver.CdcAcmSerialDriver
import com.hoho.android.usbserial.driver.Ch34xSerialDriver
import com.hoho.android.usbserial.driver.Cp21xxSerialDriver
import com.hoho.android.usbserial.driver.FtdiSerialDriver
import com.hoho.android.usbserial.driver.ProlificSerialDriver
import com.hoho.android.usbserial.driver.UsbSerialDriver
import com.hoho.android.usbserial.driver.UsbSerialPort
import com.hoho.android.usbserial.driver.UsbSerialProber
import com.hoho.android.usbserial.util.SerialInputOutputManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * USB OTG serial adapters for Revline (phone or tablet as the USB host).
 *
 * Drivers come from usb-serial-for-android (MIT): FTDI, CH340/CH341,
 * CP210x, PL2303 and USB CDC-ACM. Flutter talks to it over
 *  - MethodChannel "revline/usb": list, requestPermission, open, setBaud,
 *    write, flush, close
 *  - EventChannel "revline/usb/events": {t: data|closed|attached|detached}
 */
class UsbSerialBridge(context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val ctx = context.applicationContext
    private val usb = ctx.getSystemService(Context.USB_SERVICE) as UsbManager
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var sink: EventChannel.EventSink? = null
    private val pendingEvents = mutableListOf<Map<String, Any?>>()
    private val open = mutableMapOf<Int, OpenPort>()
    private var nextHandle = 1
    private val waitingPermission = mutableMapOf<String, MutableList<MethodChannel.Result>>()

    private class OpenPort(
        val deviceName: String,
        val port: UsbSerialPort,
        val ioManager: SerialInputOutputManager,
    )

    private val permissionAction = "${ctx.packageName}.USB_PERMISSION"

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context, intent: Intent) {
            val device = deviceFrom(intent) ?: return
            when (intent.action) {
                permissionAction -> {
                    val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                    waitingPermission.remove(device.deviceName)?.forEach { it.success(granted || usb.hasPermission(device)) }
                }
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> emit(describe(device) + mapOf("t" to "attached"))
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    open.filterValues { it.deviceName == device.deviceName }.keys.toList()
                        .forEach { closePort(it, "unplugged") }
                    emit(mapOf("t" to "detached", "id" to device.deviceName))
                }
            }
        }
    }

    init {
        MethodChannel(messenger, "revline/usb").setMethodCallHandler(this)
        EventChannel(messenger, "revline/usb/events").setStreamHandler(this)
        val filter = IntentFilter().apply {
            addAction(permissionAction)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            ctx.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            ctx.registerReceiver(receiver, filter)
        }
    }

    /** Called when Android started or resumed the app because an adapter was plugged in. */
    fun onLaunchIntent(intent: Intent?) {
        if (intent?.action != UsbManager.ACTION_USB_DEVICE_ATTACHED) return
        val device = deviceFrom(intent) ?: return
        emit(describe(device) + mapOf("t" to "attached", "launch" to true))
    }

    fun dispose() {
        open.keys.toList().forEach { closePort(it, null) }
        try {
            ctx.unregisterReceiver(receiver)
        } catch (_: Exception) {
        }
        io.shutdown()
    }

    // ── Flutter ──

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        pendingEvents.forEach { events.success(it) }
        pendingEvents.clear()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(event: Map<String, Any?>) {
        main.post {
            val s = sink
            if (s == null) {
                if (event["t"] == "attached") pendingEvents.add(event)
            } else {
                s.success(event)
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "list" -> result.success(usb.deviceList.values.map { describe(it) })
                "requestPermission" -> requestPermission(call.argument<String>("id")!!, result)
                "open" -> openPort(call.argument<String>("id")!!, call.argument<Int>("baud")!!, result)
                "setBaud" -> {
                    val p = portFor(call, result) ?: return
                    val baud = call.argument<Int>("baud")!!
                    io.execute {
                        try {
                            p.port.setParameters(baud, 8, UsbSerialPort.STOPBITS_1, UsbSerialPort.PARITY_NONE)
                            main.post { result.success(null) }
                        } catch (e: Exception) {
                            main.post { result.error("baud", "$baud baud rejected: ${e.message}", null) }
                        }
                    }
                }
                "write" -> {
                    val p = portFor(call, result) ?: return
                    val data = call.argument<ByteArray>("data")!!
                    io.execute {
                        try {
                            p.port.write(data, 1000)
                            main.post { result.success(null) }
                        } catch (e: Exception) {
                            main.post { result.error("write", e.message ?: "write failed", null) }
                        }
                    }
                }
                "flush" -> {
                    val p = portFor(call, result) ?: return
                    io.execute {
                        try {
                            p.port.purgeHwBuffers(false, true)
                        } catch (_: Exception) {
                            // Not every chip supports purging; harmless.
                        }
                        main.post { result.success(null) }
                    }
                }
                "setBreak" -> {
                    // K-line (KKL) cables: 5-baud wake-up and fast init hold TX low.
                    val p = portFor(call, result) ?: return
                    val on = call.argument<Boolean>("on")!!
                    io.execute {
                        try {
                            p.port.setBreak(on)
                            main.post { result.success(null) }
                        } catch (e: UnsupportedOperationException) {
                            main.post { result.error("break", "this USB chip can't send a break", null) }
                        } catch (e: Exception) {
                            main.post { result.error("break", e.message ?: "setBreak failed", null) }
                        }
                    }
                }
                "close" -> {
                    closePort(call.argument<Int>("h")!!, null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("usb", e.message ?: e.toString(), null)
        }
    }

    private fun portFor(call: MethodCall, result: MethodChannel.Result): OpenPort? {
        val p = open[call.argument<Int>("h")!!]
        if (p == null) result.error("closed", "port is not open", null)
        return p
    }

    // ── devices ──

    private fun deviceFrom(intent: Intent): UsbDevice? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
        }

    private fun driverFor(device: UsbDevice): UsbSerialDriver? {
        UsbSerialProber.getDefaultProber().probeDevice(device)?.let { return it }
        // Unknown VID/PID that still presents a standard CDC-ACM serial interface.
        for (i in 0 until device.interfaceCount) {
            val c = device.getInterface(i).interfaceClass
            if (c == UsbConstants.USB_CLASS_COMM || c == UsbConstants.USB_CLASS_CDC_DATA) return CdcAcmSerialDriver(device)
        }
        return null
    }

    private fun chipName(d: UsbSerialDriver?): String = when (d) {
        is FtdiSerialDriver -> "FTDI"
        is Ch34xSerialDriver -> "WCH CH340"
        is Cp21xxSerialDriver -> "Silicon Labs CP210x"
        is ProlificSerialDriver -> "Prolific PL2303"
        is CdcAcmSerialDriver -> "USB CDC"
        null -> ""
        else -> d.javaClass.simpleName.removeSuffix("SerialDriver")
    }

    private fun describe(d: UsbDevice): Map<String, Any?> {
        val driver = driverFor(d)
        val permitted = usb.hasPermission(d)
        val serial = if (permitted) try { d.serialNumber } catch (_: SecurityException) { null } else null
        return mapOf(
            "id" to d.deviceName,
            "vid" to d.vendorId,
            "pid" to d.productId,
            "manufacturer" to try { d.manufacturerName } catch (_: Exception) { null },
            "product" to try { d.productName } catch (_: Exception) { null },
            "serial" to serial,
            "chip" to chipName(driver),
            "supported" to (driver != null),
            "ports" to (driver?.ports?.size ?: 0),
            "permitted" to permitted,
        )
    }

    private fun requestPermission(id: String, result: MethodChannel.Result) {
        val device = usb.deviceList[id]
        if (device == null) {
            result.error("gone", "That USB device is no longer plugged in", null)
            return
        }
        if (usb.hasPermission(device)) {
            result.success(true)
            return
        }
        val list = waitingPermission.getOrPut(id) { mutableListOf() }
        list.add(result)
        if (list.size > 1) return // a request is already on screen
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val intent = Intent(permissionAction).setPackage(ctx.packageName)
        usb.requestPermission(device, PendingIntent.getBroadcast(ctx, id.hashCode(), intent, flags))
    }

    private fun openPort(id: String, baud: Int, result: MethodChannel.Result) {
        val device = usb.deviceList[id]
        if (device == null) {
            result.error("gone", "That USB device is no longer plugged in", null)
            return
        }
        if (!usb.hasPermission(device)) {
            result.error("permission", "Revline does not have permission for this USB device", null)
            return
        }
        val driver = driverFor(device)
        if (driver == null || driver.ports.isEmpty()) {
            result.error("unsupported", "Not a USB serial adapter Revline knows (VID ${"%04X".format(device.vendorId)})", null)
            return
        }
        val connection = usb.openDevice(device)
        if (connection == null) {
            result.error("open", "Android refused to open the device", null)
            return
        }
        val port = driver.ports[0]
        try {
            port.open(connection)
            port.setParameters(baud, 8, UsbSerialPort.STOPBITS_1, UsbSerialPort.PARITY_NONE)
            try {
                port.dtr = true
                port.rts = true
            } catch (_: Exception) {
                // Some chips have no modem lines.
            }
        } catch (e: Exception) {
            try {
                port.close()
            } catch (_: Exception) {
            }
            connection.close()
            result.error("open", e.message ?: "could not open the port", null)
            return
        }
        val handle = nextHandle++
        val manager = SerialInputOutputManager(port, object : SerialInputOutputManager.Listener {
            override fun onNewData(data: ByteArray) {
                main.post { sink?.success(mapOf("t" to "data", "h" to handle, "d" to data)) }
            }

            override fun onRunError(e: Exception) {
                main.post { closePort(handle, "link error: ${e.message}") }
            }
        })
        open[handle] = OpenPort(device.deviceName, port, manager)
        manager.start()
        result.success(handle)
    }

    private fun closePort(handle: Int, reason: String?) {
        val p = open.remove(handle) ?: return
        try {
            p.ioManager.listener = null
            p.ioManager.stop()
        } catch (_: Exception) {
        }
        try {
            p.port.close()
        } catch (_: Exception) {
        }
        main.post { sink?.success(mapOf("t" to "closed", "h" to handle, "reason" to reason)) }
    }
}
