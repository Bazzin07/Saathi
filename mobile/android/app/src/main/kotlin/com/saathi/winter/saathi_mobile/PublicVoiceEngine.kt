package com.saathi.winter.saathi_mobile

import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** One public conversation with no UI, registered plugins or personal channels. Main thread only. */
internal class PublicVoiceEngine(context: Context, onReady: () -> Unit = {}) {
    private val engine = FlutterEngine(context.applicationContext, null, false)
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "saathi/public_voice")
    var ready = false
        private set
    private var closed = false

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                val firstReady = !ready
                ready = true
                result.success(null)
                if (firstReady) onReady()
            } else {
                result.notImplemented()
            }
        }
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundle, "saathiPublicVoiceMain"),
        )
    }

    fun turn(text: String, language: String, onReply: (String?) -> Unit): Boolean {
        if (!ready || closed || text.length > 256) return false
        channel.invokeMethod("turn", mapOf("text" to text, "language" to language), object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (closed) return
                val response = result as? Map<*, *>
                if (response?.get("active") == false) close()
                onReply(response?.get("reply") as? String)
            }

            override fun error(code: String, message: String?, details: Any?) {
                if (!closed) onReply(null)
            }

            override fun notImplemented() {
                if (!closed) onReply(null)
            }
        })
        return true
    }

    fun close() {
        if (closed) return
        closed = true
        ready = false
        channel.setMethodCallHandler(null)
        engine.destroy()
    }
}
