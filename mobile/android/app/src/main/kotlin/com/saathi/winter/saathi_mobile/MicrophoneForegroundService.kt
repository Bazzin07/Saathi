package com.saathi.winter.saathi_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AudioEffect
import android.os.Build
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.Process

/** Owns live PCM while its subclass processes frames synchronously in memory. */
abstract class MicrophoneForegroundService : Service() {
    companion object {
        const val START = "saathi.microphone.start"
        private const val STOP = "saathi.microphone.stop"
        private const val CHANNEL = "saathi_microphone"
        const val NOTIFICATION_ID = 5143
        private const val SAMPLE_RATE = 16_000
        private const val FRAME_SIZE = 320

        fun startFromVisibleActivity(
            activity: Activity,
            service: Class<out MicrophoneForegroundService>,
        ): Boolean {
            if (!activity.hasWindowFocus() ||
                activity.getSystemService(KeyguardManager::class.java)?.isKeyguardLocked != false ||
                activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED ||
                notificationManager(activity) == null) return false
            return runCatching {
                // Visible callers can start the service normally. It promotes
                // itself only after repeating the permission checks.
                activity.startService(Intent(activity, service).setAction(START)) != null
            }.getOrDefault(false)
        }

        private fun notificationManager(context: Context): NotificationManager? {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return null
            if (!manager.areNotificationsEnabled()) return null
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL, context.getString(R.string.microphone_channel),
                        NotificationManager.IMPORTANCE_LOW,
                    ),
                )
                if (manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) {
                    return null
                }
            }
            return manager
        }
    }

    protected abstract val notificationText: String

    /** The frame is reused and cleared. A consumer must never retain it. */
    protected abstract fun acceptFrame(frame: ShortArray)

    protected val isCapturing: Boolean get() = reading
    protected open val useCommunicationCapture = false
    @Volatile protected var echoCancellationEnabled = false
        private set
    protected open fun onCaptureStopped() = Unit

    protected fun finishCapture() {
        stopConsumer()
        stopSelf()
    }

    protected fun parkCapture(): Boolean {
        val notification = microphoneNotification(getString(R.string.microphone_paused)) ?: return false
        if (!reading || consumerStopped) return false
        parked = true
        stopRecording()
        getSystemService(NotificationManager::class.java)?.notify(NOTIFICATION_ID, notification)
        return true
    }

    protected fun resumeCapture(): Boolean {
        if (!parked || consumerStopped || !mayCapture()) return false
        val notification = microphoneNotification() ?: return false
        if (SpeechAudioOwnership.heldBy(this) || !SpeechAudioOwnership.acquire(this)) return false
        parked = false
        getSystemService(NotificationManager::class.java)?.notify(NOTIFICATION_ID, notification)
        return startCaptureThread()
    }

    @Volatile private var reading = false
    @Volatile private var recorder: AudioRecord? = null
    private val captureGate = Any()
    private val lifecycle = Handler(Looper.getMainLooper())
    private var started = false
    private var consumerStopped = false
    private var parked = false
    private var captureEpoch = 0

    final override fun onBind(intent: Intent?): IBinder? = null

    final override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != START) {
            finishCapture()
            return START_NOT_STICKY
        }
        if (started || consumerStopped) return START_NOT_STICKY
        if (!mayCapture() || !SpeechAudioOwnership.acquire(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val notification = microphoneNotification()
            if (notification == null) {
                SpeechAudioOwnership.release(this)
                stopSelf()
                return START_NOT_STICKY
            }
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            started = true
            if (!startCaptureThread()) finishCapture()
        } catch (_: RuntimeException) {
            reading = false
            SpeechAudioOwnership.release(this)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun startCaptureThread(): Boolean {
        val epoch = ++captureEpoch
        reading = true
        return try {
            Thread({ capture(epoch) }, "saathi-microphone").start()
            true
        } catch (_: RuntimeException) {
            reading = false
            SpeechAudioOwnership.release(this)
            false
        }
    }

    private fun mayCapture(): Boolean =
        checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    @Suppress("DEPRECATION")
    private fun microphoneNotification(text: String = notificationText): Notification? {
        if (notificationManager(this) == null) return null
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this)
        }
        val stop = PendingIntent.getService(
            this, NOTIFICATION_ID, Intent(this, javaClass).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return builder.setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(getString(R.string.microphone_title))
            .setContentText(text)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, getString(R.string.microphone_stop), stop).build())
            .build()
    }

    @SuppressLint("MissingPermission")
    private fun capture(epoch: Int) {
        val frame = ShortArray(FRAME_SIZE)
        var record: AudioRecord? = null
        var echo: AcousticEchoCanceler? = null
        try {
            if (!reading || !mayCapture()) return
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            val minimum = AudioRecord.getMinBufferSize(
                SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minimum <= 0) return
            val stream = AudioRecord.Builder()
                .setAudioSource(if (useCommunicationCapture) MediaRecorder.AudioSource.VOICE_COMMUNICATION
                    else MediaRecorder.AudioSource.VOICE_RECOGNITION)
                .setAudioFormat(
                    AudioFormat.Builder().setSampleRate(SAMPLE_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build(),
                )
                .setBufferSizeInBytes(maxOf(minimum, FRAME_SIZE * Short.SIZE_BYTES * 4))
                .build()
            record = stream
            synchronized(captureGate) {
                if (!reading || stream.state != AudioRecord.STATE_INITIALIZED) return
                recorder = stream
                if (useCommunicationCapture) {
                    echo = runCatching { AcousticEchoCanceler.create(stream.audioSessionId) }.getOrNull()
                    echoCancellationEnabled = runCatching {
                        echo?.let { it.setEnabled(true) == AudioEffect.SUCCESS && it.enabled } == true
                    }.getOrDefault(false)
                }
                stream.startRecording()
            }

            var offset = 0
            while (reading) {
                val count = stream.read(frame, offset, frame.size - offset, AudioRecord.READ_BLOCKING)
                if (count <= 0 || !reading) break
                offset += count
                if (offset == frame.size) {
                    acceptFrame(frame)
                    offset = 0
                }
            }
        } catch (_: RuntimeException) {
            // Permission, a stopped source or a device audio failure ends capture.
        } finally {
            reading = false
            echoCancellationEnabled = false
            recorder = null
            frame.fill(0)
            runCatching { echo?.release() }
            record?.let {
                runCatching { it.stop() }
                runCatching { it.release() }
            }
            SpeechAudioOwnership.release(this)
            lifecycle.post { if (epoch == captureEpoch && !parked) finishCapture() }
        }
    }

    final override fun onDestroy() {
        stopRecording()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopConsumer()
        super.onDestroy()
    }

    private fun stopRecording() = synchronized(captureGate) {
        reading = false
        recorder?.let { runCatching { it.stop() } }
    }

    private fun stopConsumer() {
        reading = false
        if (consumerStopped) return
        consumerStopped = true
        onCaptureStopped()
    }
}
