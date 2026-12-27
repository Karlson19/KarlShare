package com.karlshare.karlshare

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * Only a window. The Flutter engine, and the transfer engine inside it, belong
 * to the process, so closing this screen does not stop a transfer.
 */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        Bridge.engine(context)

    override fun shouldDestroyEngineWithHost() = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Bridge.activity = this
        if (savedInstanceState == null) Bridge.received(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Bridge.received(intent)
    }

    override fun onDestroy() {
        if (Bridge.activity === this) Bridge.activity = null
        super.onDestroy()
    }

    @Deprecated("The replacement needs a different activity base class")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!Bridge.files.onResult(requestCode, resultCode, data)) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
