package com.saathi.winter.saathi_mobile

import android.content.Context
import android.media.AudioAttributes
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/** Main-thread playback restricted to installed voices. The caller owns the audio lease. */
internal class OfflineSpeechOutput(context: Context) {
    private class Request(
        val allowed: () -> Boolean,
        val onStart: (() -> Unit)?,
        val onComplete: (String?) -> Unit,
    )

    private val application = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var request: Request? = null
    private var engine: TextToSpeech? = null
    val busy: Boolean get() = request != null
    var speaking: Boolean = false
        private set

    fun speak(
        text: String,
        locale: String,
        allowed: () -> Boolean,
        onStart: (() -> Unit)? = null,
        onComplete: (String?) -> Unit,
    ) {
        check(!busy)
        val turn = Request(allowed, onStart, onComplete)
        request = turn
        if (!allowed()) return finish(turn, "cancelled")
        main.postDelayed({ finish(turn, "failed") }, 60_000L)
        try {
            engine = TextToSpeech(application) { status ->
                // Wait until the engine reference has been assigned.
                main.post {
                    if (request !== turn) return@post
                    val ready = engine
                    if (status == TextToSpeech.SUCCESS && ready != null) play(turn, text, locale, ready)
                    else finish(turn, "unavailable")
                }
            }
        } catch (_: RuntimeException) {
            finish(turn, "unavailable")
        }
    }

    private fun play(turn: Request, text: String, locale: String, engine: TextToSpeech) {
        if (!turn.allowed()) return finish(turn, "cancelled")
        try {
            val language = Locale.forLanguageTag(locale)
            val voice = engine.voices.orEmpty()
                .filter { it.locale.language == language.language && !it.isNetworkConnectionRequired &&
                    TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty() }
                .maxWithOrNull(
                    compareBy<Voice> { it.locale.country == language.country }
                        .thenBy { it.quality }
                        .thenByDescending { it.latency }
                )
            if (voice == null || engine.setVoice(voice) != TextToSpeech.SUCCESS) {
                return finish(turn, "unavailable")
            }
            engine.setSpeechRate(0.93f)
            val listener = object : UtteranceProgressListener() {
                override fun onStart(id: String?) {
                    main.post {
                        if (request !== turn) return@post
                        speaking = true
                        turn.onStart?.invoke()
                    }
                }
                override fun onDone(id: String?) { main.post { finish(turn, null) } }
                override fun onStop(id: String?, interrupted: Boolean) {
                    main.post { finish(turn, "cancelled") }
                }
                @Deprecated("Required for older engines")
                override fun onError(id: String?) { main.post { finish(turn, "failed") } }
            }
            if (turn.onStart != null) {
                val attributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
                if (engine.setAudioAttributes(attributes) != TextToSpeech.SUCCESS) return finish(turn, "failed")
            }
            if (engine.setOnUtteranceProgressListener(listener) != TextToSpeech.SUCCESS ||
                engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "reply") != TextToSpeech.SUCCESS) {
                finish(turn, "failed")
            }
        } catch (_: RuntimeException) {
            finish(turn, "unavailable")
        }
    }

    private fun finish(turn: Request, failure: String?) {
        if (request !== turn) return
        val error = failure ?: if (turn.allowed()) null else "cancelled"
        release(stop = error != null)
        turn.onComplete(error)
    }

    fun cancel() = release(stop = true)

    fun interrupt() { request?.let { finish(it, "interrupted") } }

    private fun release(stop: Boolean) {
        request = null
        speaking = false
        main.removeCallbacksAndMessages(null)
        engine?.let {
            if (stop) runCatching { it.stop() }
            runCatching { it.shutdown() }
        }
        engine = null
    }
}
