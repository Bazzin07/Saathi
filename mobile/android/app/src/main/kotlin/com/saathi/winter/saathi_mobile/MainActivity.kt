package com.saathi.winter.saathi_mobile

import android.Manifest
import android.app.KeyguardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Foreground recognition and hosted reply playback. */
class MainActivity : FlutterActivity() {
    private class Turn(
        val locale: String, val result: MethodChannel.Result, val activityId: Int?,
        val multilingual: Boolean,
    )

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var active: Turn? = null
    private var permissionFor: Turn? = null
    @Volatile private var resumed = false
    private var recognizer: SpeechRecognizer? = null
    private var replyPlayer: MediaPlayer? = null
    private val voiceSetup by lazy { OfflineVoiceSetup(this) }
    private val micRequest = 4721
    private fun isVisibleAndUnlocked() =
        resumed && getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
        else window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saathi/speech")
        channel?.setMethodCallHandler(::handleSpeech)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus && replyPlayer != null) cancelTurn()
    }

    private fun handleSpeech(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installRecognition" -> {
                if (!isVisibleAndUnlocked() || active != null) {
                    return result.error("busy", "Open Saathi and pause voice to set up a language.", null)
                }
                return voiceSetup.install(call.arguments as? String, result)
            }
            "stop" -> {
                cancelTurn()
                return result.success(null)
            }
            "playReply" -> {
                val args = call.arguments as? Map<*, *>
                val bytes = (args?.get("bytes") ?: call.arguments) as? ByteArray
                return playHostedReply(bytes, args?.get("activityId") as? Int, result)
            }
            "listen" -> Unit
            else -> return result.notImplemented()
        }
        if (!isVisibleAndUnlocked()) return result.error("cancelled", "Unlock and open Saathi to use speech.", null)
        if (permissionFor != null) return result.error("busy", "Finish the microphone prompt.", null)
        val args = call.arguments as? Map<*, *>
        val locale = args?.get("locale") as? String
        if (locale != "hi-IN" && locale != "en-IN") {
            return result.error("invalid", "Choose Hindi or English.", null)
        }
        cancelTurn()
        val turn = Turn(locale, result, args["activityId"] as? Int, args["multilingual"] == true)
        active = turn
        main.postDelayed({ finish(turn, "no_match") }, 30_000L)
        listenOrAsk(turn)
    }

    private fun playHostedReply(bytes: ByteArray?, activityId: Int?, result: MethodChannel.Result) {
        if (!isVisibleAndUnlocked() || !hasWindowFocus()) {
            return result.error("cancelled", "Saathi is not in view.", null)
        }
        if (bytes == null || bytes.size !in 45..964_096 || permissionFor != null) {
            return result.error("unavailable", "Reply audio unavailable.", null)
        }
        cancelTurn()
        val turn = Turn("", result, activityId, false)
        active = turn
        if (!SpeechAudioOwnership.acquire(turn)) return finish(turn, "busy")
        try {
            val player = MediaPlayer()
            replyPlayer = player
            player.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANT)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build())
            player.setDataSource(object : MediaDataSource() {
                override fun getSize() = bytes.size.toLong()
                override fun readAt(position: Long, target: ByteArray, offset: Int, size: Int): Int {
                    if (position !in 0 until getSize()) return -1
                    val start = position.toInt()
                    val count = minOf(size, bytes.size - start)
                    bytes.copyInto(target, offset, start, start + count)
                    return count
                }
                override fun close() = Unit
            })
            player.setOnPreparedListener {
                if (active !== turn) return@setOnPreparedListener
                if (!isVisibleAndUnlocked() || !hasWindowFocus() || !SpeechAudioOwnership.heldBy(turn)) {
                    finish(turn, "cancelled")
                } else {
                    try {
                        it.start()
                        turn.activityId?.let { id -> channel?.invokeMethod("playbackStarted", id) }
                    } catch (_: RuntimeException) {
                        finish(turn, "unavailable")
                    }
                }
            }
            player.setOnCompletionListener { finish(turn) }
            player.setOnErrorListener { _, _, _ ->
                finish(turn, "unavailable")
                true
            }
            main.postDelayed({ finish(turn, "unavailable") }, 35_000L)
            player.prepareAsync()
        } catch (_: Exception) {
            finish(turn, "unavailable")
        }
    }

    private fun listenOrAsk(turn: Turn) {
        if (active !== turn) return
        if (!isVisibleAndUnlocked()) return finish(turn, "cancelled")
        try {
            if (Build.VERSION.SDK_INT < 31 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(this)) {
                return finish(turn, "unavailable")
            }
            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                permissionFor = turn
                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), micRequest)
                return
            }
            if (!SpeechAudioOwnership.acquire(turn)) return finish(turn, "busy")
            // EXTRA_PREFER_OFFLINE alone is a hint. Never use the general recognizer.
            val engine = SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
            recognizer = engine
            engine.setRecognitionListener(object : RecognitionListener {
                override fun onResults(results: Bundle?) {
                    val transcript = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()?.trim()
                    if (transcript.isNullOrEmpty()) finish(turn, "no_match")
                    else finish(turn, transcript = transcript)
                }

                override fun onError(error: Int) = finish(turn, when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "no_match"
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission"
                    SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "language_unavailable"
                    SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "language_unsupported"
                    else -> "failed"
                })

                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {
                    if (active === turn && isVisibleAndUnlocked()) {
                        turn.activityId?.let { channel?.invokeMethod("speechStarted", it) }
                    }
                }
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            startRecognition(turn, engine, offlineRecognitionIntent(turn.locale))
        } catch (_: RuntimeException) {
            permissionFor = null
            finish(turn, "unavailable")
        }
    }

    private fun startRecognition(turn: Turn, engine: SpeechRecognizer, intent: Intent) {
        var started = false
        fun start(support: RecognitionSupport? = null) {
            if (started || active !== turn) return
            if (!isVisibleAndUnlocked()) {
                finish(turn, "cancelled")
                return
            }
            started = true
            if (support != null) {
                val installed = support.installedOnDeviceLanguages
                if (turn.locale !in installed) {
                    val missing = when {
                        turn.locale in support.pendingOnDeviceLanguages -> "language_pending"
                        turn.locale in support.supportedOnDeviceLanguages || installed.isNotEmpty() -> "language_unavailable"
                        else -> null
                    }
                    if (missing != null) return finish(turn, missing)
                }
                if (Build.VERSION.SDK_INT >= 34 && turn.multilingual &&
                    "en-IN" in installed && "hi-IN" in installed
                ) {
                    intent.putExtra(RecognizerIntent.EXTRA_ENABLE_LANGUAGE_SWITCH, RecognizerIntent.LANGUAGE_SWITCH_BALANCED)
                    intent.putStringArrayListExtra(
                        RecognizerIntent.EXTRA_LANGUAGE_SWITCH_ALLOWED_LANGUAGES, arrayListOf("en-IN", "hi-IN"),
                    )
                }
            }
            try {
                engine.startListening(intent)
            } catch (_: RuntimeException) {
                finish(turn, "unavailable")
            }
        }
        // Older recognizers and ambiguous checks receive one attempt in the selected offline locale.
        if (Build.VERSION.SDK_INT < 33) return start()
        main.postDelayed({ start() }, 700)
        try {
            engine.checkRecognitionSupport(intent, mainExecutor, object : RecognitionSupportCallback {
                override fun onSupportResult(support: RecognitionSupport) = start(support)

                override fun onError(error: Int) {
                    if (started || active !== turn) return
                    when (error) {
                        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> finish(turn, "language_unavailable")
                        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> finish(turn, "language_unsupported")
                        else -> start()
                    }
                }
            })
        } catch (_: RuntimeException) {
            start()
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code != micRequest) return
        val turn = permissionFor ?: return
        permissionFor = null
        if (turn !== active) return
        if (grants.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
            finish(turn, "permission")
        } else if (resumed) {
            listenOrAsk(turn)
        }
        // A system permission sheet may return the result before onResume.
    }

    private fun finish(turn: Turn, error: String? = null, transcript: String? = null) {
        if (active !== turn) return // Ignore callbacks from a cancelled or completed turn.
        val failure = error ?: if (isVisibleAndUnlocked()) null else "cancelled"
        active = null
        main.removeCallbacksAndMessages(null)
        recognizer?.let {
            if (failure != null) runCatching { it.cancel() }
            runCatching { it.destroy() }
        }
        recognizer = null
        replyPlayer?.release()
        replyPlayer = null
        SpeechAudioOwnership.release(turn)
        if (failure == null) turn.result.success(transcript)
        else turn.result.error(failure, "Speech stopped. You can type instead.", null)
    }

    private fun cancelTurn() { active?.let { finish(it, "cancelled") } }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (permissionFor == null && recognizer == null && replyPlayer == null) {
            active?.let { listenOrAsk(it) }
        }
    }

    override fun onPause() {
        resumed = false
        if (permissionFor == null) cancelTurn()
        super.onPause()
    }

    override fun onStop() {
        cancelTurn()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        cancelTurn()
        voiceSetup.close()
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
