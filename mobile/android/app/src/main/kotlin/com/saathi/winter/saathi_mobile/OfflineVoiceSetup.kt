package com.saathi.winter.saathi_mobile

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.ModelDownloadListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel

internal fun offlineRecognitionIntent(locale: String) =
    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
    }

/** Requests a model download without opening the microphone. */
internal class OfflineVoiceSetup(private val activity: Activity) {
    private class Request(val engine: SpeechRecognizer, val result: MethodChannel.Result)

    private val handler = Handler(Looper.getMainLooper())
    private var pending: Request? = null

    fun install(locale: String?, result: MethodChannel.Result) {
        if (locale != "hi-IN" && locale != "en-IN") {
            return result.error("invalid", "Choose Hindi or English.", null)
        }
        if (Build.VERSION.SDK_INT < 33 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
            return result.error("language_unsupported", "Offline model setup is unavailable.", null)
        }
        if (pending != null) return result.error("busy", "Voice setup is already running.", null)
        val request = try {
            Request(SpeechRecognizer.createOnDeviceSpeechRecognizer(activity), result)
        } catch (_: RuntimeException) {
            return result.error("unavailable", "Voice setup is unavailable.", null)
        }
        pending = request
        val intent = offlineRecognitionIntent(locale)
        handler.postDelayed({ finish(request, "language_pending") }, 60_000L)
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                request.engine.triggerModelDownload(intent, activity.mainExecutor, object : ModelDownloadListener {
                    override fun onProgress(completedPercent: Int) {}
                    override fun onScheduled() = finish(request, "language_pending")
                    override fun onSuccess() = finish(request)
                    override fun onError(error: Int) {
                        if (pending !== request) return
                        when (error) {
                            SpeechRecognizer.ERROR_CANNOT_LISTEN_TO_DOWNLOAD_EVENTS -> schedule(request, intent)
                            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> finish(request, "language_unsupported")
                            else -> finish(request, "unavailable")
                        }
                    }
                })
            } else {
                schedule(request, intent)
            }
        } catch (_: RuntimeException) {
            finish(request, "unavailable")
        }
    }

    private fun schedule(request: Request, intent: Intent) {
        if (Build.VERSION.SDK_INT < 33) return finish(request, "language_unsupported")
        try {
            request.engine.triggerModelDownload(intent)
            finish(request, "language_pending")
        } catch (_: RuntimeException) {
            finish(request, "unavailable")
        }
    }

    private fun finish(request: Request, error: String? = null) {
        if (pending !== request) return
        pending = null
        handler.removeCallbacksAndMessages(null)
        runCatching { request.engine.destroy() }
        if (error == null) request.result.success(true)
        else request.result.error(error, "Offline voice setup has not completed.", null)
    }

    fun close() {
        pending?.let { finish(it, "cancelled") }
    }
}
