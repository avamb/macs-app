package com.arenasoldout.macs

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity

class MainActivity: FlutterActivity() {
    // The fallback page opens an explicit Android intent with S.code.
    // app_links reads the URI, so restore the fragment before plugin dispatch.
    private fun restorePairFragment(value: Intent?) {
        val uri = value?.data ?: return
        if (value.action != Intent.ACTION_VIEW || uri.scheme != "https" ||
            uri.host != "api.arenasoldout.com" || uri.path != "/scan/pair" ||
            uri.port !in listOf(-1, 443) || uri.userInfo != null ||
            uri.query != null || !uri.fragment.isNullOrEmpty()) return
        val code = value.getStringExtra("code") ?: return
        if (!Regex("[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{8}").matches(code)) return
        value.data = uri.buildUpon().fragment(code).build()
        value.removeExtra("code")
    }

    override fun onNewIntent(intent: Intent) {
        restorePairFragment(intent)
        super.onNewIntent(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        restorePairFragment(intent)
        super.onCreate(savedInstanceState)
        // The camera result and the app switcher can both expose guest names.
        if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}
