package com.revline.revline

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var usb: UsbSerialBridge? = null
    private var storage: StorageBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        usb = UsbSerialBridge(this, messenger).also { it.onLaunchIntent(intent) }
        NetBridge(this, messenger)
        storage = StorageBridge(this, messenger)
    }

    // launchMode is singleTop: plugging an adapter in while Revline is open lands here.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        usb?.onLaunchIntent(intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        storage?.onPermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        usb?.dispose()
        usb = null
        super.onDestroy()
    }
}
