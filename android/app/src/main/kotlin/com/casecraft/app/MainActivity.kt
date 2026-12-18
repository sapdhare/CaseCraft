package com.casecraft.app

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Prevent screenshots, screen recording and unredacted task-switcher previews.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}
