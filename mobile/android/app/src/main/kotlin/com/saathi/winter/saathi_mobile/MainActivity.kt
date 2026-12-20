package com.saathi.winter.saathi_mobile

import android.Manifest
import android.app.KeyguardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/** Foreground recognition, hosted reply playback and the separate offline rehearsal. */
class MainActivity : FlutterActivity() {
    private class Turn(
        val locale: String, val result: MethodChannel.Result, val activityId: Int?,
        val multilingual: Boolean,
    )

    private val main = Handler(Looper.getMainLooper())
    private val handoffMain = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var localityChannel: MethodChannel? = null
    private val locality by lazy { ForegroundLocality(this, ::isVisibleAndUnlocked) }
    private var contextChannel: MethodChannel? = null
    private var bookingChannel: MethodChannel? = null
    private var reminderChannel: MethodChannel? = null
    private var handoffChannel: MethodChannel? = null
    private var windowEpoch = 0
    private var active: Turn? = null
    private var permissionFor: Turn? = null
    @Volatile private var resumed = false
    private var recognizer: SpeechRecognizer? = null
    private var replyPlayer: MediaPlayer? = null
    private val voiceSetup by lazy { OfflineVoiceSetup(this) }
    private val speaker by lazy { OfflineSpeechOutput(this) }
    private val micRequest = 4721
    private val reminderRequest = 4722
    private val forecastRequest = 4724
    private var forecastChannel: MethodChannel? = null
    private var forecastPermission: Pair<String, MethodChannel.Result>? = null
    private var forecastGranted = false
    private var reminderPermission: MethodChannel.Result? = null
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
        localityChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saathi/locality")
        localityChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "approximate" -> locality.request(result)
                "resolve" -> locality.resolve(call.arguments as? String, result)
                else -> result.notImplemented()
            }
        }
        val bookingRecovery = BookingRecoveryStore(noBackupFilesDir)
        contextChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saathi/context")
        contextChannel?.setMethodCallHandler { call, result ->
            when {

                !isVisibleAndUnlocked() -> result.error("unavailable", "Open and unlock Saathi.", null)
                call.method == "openFamilySms" -> {
                    val recipient = call.argument<String>("recipient")
                    val message = call.argument<String>("message")
                    if (recipient == null || !Regex("[+]?[0-9]{7,15}").matches(recipient) ||
                        message.isNullOrBlank() || message.length > 480 ||
                        message.any { it.code in 0..8 || it.code in 11..31 || it.code == 127 ||
                            it.code in 0x202A..0x202E || it.code in 0x2066..0x2069 }) {
                        result.success(false)
                    } else {
                        result.success(runCatching {
                            startActivity(Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", recipient, null))
                                .putExtra("sms_body", message))
                            true
                        }.getOrDefault(false))
                    }
                }
                call.method == "privateRoot" -> result.success(filesDir.absolutePath)
                call.method == "pair" -> result.success(runCatching {
                    java.io.File(noBackupFilesDir, "companion.json").readText()
                }.getOrNull())
                call.method in setOf("bookingRecoveryRead", "bookingRecoveryReserve", "bookingRecoveryClear") -> {
                    runCatching {
                        when (call.method) {
                            "bookingRecoveryRead" -> bookingRecovery.read()
                            "bookingRecoveryReserve" -> bookingRecovery.reserve(call)
                            else -> bookingRecovery.clear(call).let { null }
                        }
                    }.onSuccess(result::success).onFailure {
                        result.error("unavailable", "Cannot access booking recovery.", null)
                    }
                }
                call.method == "defaults" -> {
                    val prefs = getSharedPreferences("companion", MODE_PRIVATE)
                    result.success(mapOf("wake" to prefs.getBoolean("wake", true),
                        "alerts" to !prefs.getBoolean("asked", false),
                        "location" to (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED)))
                }
                call.method == "wake" -> {
                    getSharedPreferences("companion", MODE_PRIVATE).edit().putBoolean("wake", call.arguments == true).apply()
                    result.success(null)
                }
                call.method == "asked" -> {
                    getSharedPreferences("companion", MODE_PRIVATE).edit().putBoolean("asked", true).apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        handoffChannel = MethodChannel(messenger, "saathi/handoff")
        handoffChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "claim" -> claimPublicConversation(result)
                "confirm" -> {
                    val id = call.arguments as? Int
                    result.success(id != null && canClaimPublicConversation() && PublicVoiceHandoff.confirm(this, id))
                }
                "end" -> {
                    val id = call.arguments as? Int
                    if (id != null) PublicVoiceHandoff.finishPrivate(this, id)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        val booking = DemoBookingStore(applicationContext)
        bookingChannel = MethodChannel(
            messenger, "saathi/booking", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        bookingChannel?.setMethodCallHandler { call, result ->
            if (!isVisibleAndUnlocked()) {
                result.error("unavailable", "Open and unlock Saathi.", null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "read" -> result.success(booking.read())
                    "replace" -> {
                        val expected = call.argument<String>("expected")
                        val updated = call.argument<String>("updated")
                        if (updated == null || updated.length !in 1..4096 ||
                            (expected != null && expected.length !in 1..4096)) {
                            result.error("invalid", "Invalid demo booking record.", null)
                        } else {
                            val changed = booking.replace(expected, updated)
                            if (changed) runCatching { DemoReminder(applicationContext).reconcile() }
                            result.success(changed)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (_: RuntimeException) {
                result.error("unavailable", "Demo booking storage unavailable.", null)
            }
        }
        forecastChannel = MethodChannel(messenger, "saathi/forecast-alerts")
        forecastChannel?.setMethodCallHandler { call, result ->
            if (!isVisibleAndUnlocked() || forecastPermission != null) {
                result.success("unavailable")
                return@setMethodCallHandler
            }
            val alerts = ForecastAlerts(applicationContext)
            when (call.method) {
                "region" -> result.success(runCatching {
                    alerts.setRegion(call.argument<String>("city")!!, call.argument<Double>("lat")!!, call.argument<Double>("lon")!!)
                    "ready"
                }.getOrDefault("unavailable"))
                "status" -> result.success(alerts.status())
                "disable" -> result.success(runCatching { alerts.setEnabled(false, "en") }.getOrDefault("unavailable"))
                "enable" -> {
                    val language = call.argument<String>("language") ?: "en"
                    if (alerts.needsPermission()) {
                        forecastPermission = language to result
                        runCatching {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), forecastRequest)
                        }.onFailure {
                            forecastPermission = null
                            result.success("unavailable")
                        }
                    } else {
                        result.success(runCatching { alerts.setEnabled(true, language) }.getOrDefault("unavailable"))
                    }
                }
                else -> result.notImplemented()
            }
        }
        reminderChannel = MethodChannel(messenger, "saathi/reminder")
        reminderChannel?.setMethodCallHandler { call, result ->
            if (call.method != "reconcile") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (!isVisibleAndUnlocked() || reminderPermission != null) {
                result.error("unavailable", "Open and unlock Saathi.", null)
                return@setMethodCallHandler
            }
            try {
                if (call.argument<Boolean>("askPermission") == true && DemoReminder(applicationContext).needsPermission()) {
                    reminderPermission = result
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), reminderRequest)
                } else {
                    reconcileReminder(result)
                }
            } catch (_: RuntimeException) {
                reminderPermission = null
                result.error("unavailable", "Phone reminder status unavailable.", null)
            }
        }
    }

    private fun claimPublicConversation(result: MethodChannel.Result) {
        if (!canClaimPublicConversation()) return result.success(null)
        val offer = PublicVoiceHandoff.take(this) ?: return result.success(null)
        val epoch = windowEpoch
        val deadline = SystemClock.uptimeMillis() + 2_000
        fun waitForMicrophone() {
            if (epoch != windowEpoch || !canClaimPublicConversation() || SystemClock.uptimeMillis() > deadline) {
                PublicVoiceHandoff.finishPrivate(this, offer.id)
                result.success(null)
            } else if (!SpeechAudioOwnership.heldBy(offer.source)) {
                result.success(offer.id)
            } else {
                handoffMain.postDelayed(::waitForMicrophone, 20)
            }
        }
        waitForMicrophone()
    }

    private fun canClaimPublicConversation() = isVisibleAndUnlocked() && hasWindowFocus() && handoffChannel != null

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        windowEpoch++
        if (!hasFocus && replyPlayer != null) cancelTurn()
        if (hasFocus && canClaimPublicConversation()) handoffChannel?.invokeMethod("foregroundReady", null)
    }

    private fun reconcileReminder(result: MethodChannel.Result) {
        try {
            result.success(DemoReminder(applicationContext).reconcile())
        } catch (_: RuntimeException) {
            result.error("unavailable", "Phone reminder status unavailable.", null)
        }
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
            "speak", "listen" -> Unit
            else -> return result.notImplemented()
        }
        if (!isVisibleAndUnlocked()) return result.error("cancelled", "Unlock and open Saathi to use speech.", null)
        if (permissionFor != null) return result.error("busy", "Finish the microphone prompt.", null)
        val args = call.arguments as? Map<*, *>
        val locale = args?.get("locale") as? String
        if (locale != "hi-IN" && locale != "en-IN") {
            return result.error("invalid", "Choose Hindi or English.", null)
        }
        val text = (args["text"] as? String)?.trim().orEmpty()
        val listen = call.method == "listen"
        if (!listen && text.length !in 1..TextToSpeech.getMaxSpeechInputLength()) {
            return result.error("invalid", "Cannot read this reply aloud.", null)
        }

        cancelTurn()
        val turn = Turn(
            locale, result, args["activityId"] as? Int,
            listen && args["multilingual"] == true,
        )
        active = turn
        if (listen) {
            main.postDelayed({ finish(turn, "no_match") }, 30_000L)
            listenOrAsk(turn)
        } else if (SpeechAudioOwnership.acquire(turn)) {
            speaker.speak(text, turn.locale, ::isVisibleAndUnlocked, onStart = {
                if (active === turn) turn.activityId?.let { channel?.invokeMethod("playbackStarted", it) }
            }) { error -> finish(turn, error) }
        } else {
            finish(turn, "busy")
        }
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
        if (locality.permissionResult(code, grants)) return
        if (code == forecastRequest) {
            val pending = forecastPermission ?: return
            if (grants.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
                forecastPermission = null
                pending.second.success("blocked")
            } else {
                forecastGranted = true
                finishForecastPermission()
            }
            return
        }
        if (code == reminderRequest) {
            val result = reminderPermission ?: return
            reminderPermission = null
            reconcileReminder(result)
            return
        }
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
        if (speaker.busy) speaker.cancel()
        SpeechAudioOwnership.release(turn)
        if (failure == null) turn.result.success(transcript)
        else turn.result.error(failure, "Speech stopped. You can type instead.", null)
    }

    private fun cancelTurn() { active?.let { finish(it, "cancelled") } }

    private fun finishForecastPermission() {
        val (language, result) = forecastPermission ?: return
        if (!forecastGranted || !resumed) return
        forecastPermission = null
        forecastGranted = false
        val state = if (isVisibleAndUnlocked()) runCatching {
            ForecastAlerts(applicationContext).setEnabled(true, language)
        }.getOrDefault("unavailable") else "unavailable"
        result.success(state)
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        locality.resume()
        finishForecastPermission()
        if (permissionFor == null && recognizer == null && replyPlayer == null && !speaker.busy) {
            active?.let { listenOrAsk(it) }
        }
    }

    override fun onPause() {
        resumed = false
        locality.pause()
        windowEpoch++
        if (permissionFor == null) cancelTurn()
        super.onPause()
    }

    override fun onStop() {
        forecastPermission?.second?.success("unavailable")
        forecastPermission = null
        forecastGranted = false
        locality.cancel()
        cancelTurn()
        PublicVoiceHandoff.relinquishPrivate(this)
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        cancelTurn()
        voiceSetup.close()
        locality.cancel()
        localityChannel?.setMethodCallHandler(null)
        localityChannel = null
        forecastChannel?.setMethodCallHandler(null)
        forecastChannel = null
        forecastPermission?.second?.success("unavailable")
        forecastPermission = null
        forecastGranted = false
        PublicVoiceHandoff.finishPrivate(this)
        windowEpoch++
        handoffChannel?.setMethodCallHandler(null)
        handoffChannel = null
        bookingChannel?.setMethodCallHandler(null)
        bookingChannel = null
        reminderChannel?.setMethodCallHandler(null)
        reminderChannel = null
        reminderPermission?.error("unavailable", "Phone reminder status unavailable.", null)
        reminderPermission = null
        contextChannel?.setMethodCallHandler(null)
        contextChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
