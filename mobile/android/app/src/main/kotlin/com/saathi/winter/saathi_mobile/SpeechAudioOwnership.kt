package com.saathi.winter.saathi_mobile

/** One native audio owner across activity speech and foreground capture. */
internal object SpeechAudioOwnership {
    private var owner: Any? = null

    @Synchronized
    fun acquire(requester: Any): Boolean {
        if (owner != null && owner !== requester) return false
        owner = requester
        return true
    }

    @Synchronized
    fun release(requester: Any) {
        if (owner === requester) owner = null
    }

    @Synchronized
    fun heldBy(requester: Any): Boolean = owner === requester
}
