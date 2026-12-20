package com.saathi.winter.saathi_mobile

/** Process-local public session transfer for the app's single demo owner. Main thread only. */
internal object PublicVoiceHandoff {
    data class Offer(
        val id: Int,
        val source: Any,
        val relinquish: () -> Boolean,
        val resume: (() -> Boolean)?,
        val stop: (() -> Unit)?,
    )

    private class Claim(val client: Any, val offer: Offer, var ready: Boolean = false)

    private var sequence = 0
    private var offer: Offer? = null
    private var claim: Claim? = null

    fun publish(source: Any, relinquish: () -> Boolean, resume: (() -> Boolean)? = null, stop: (() -> Unit)? = null) {
        offer = Offer(--sequence, source, relinquish, resume, stop)
    }

    fun withdraw(source: Any) {
        if (offer?.source === source) offer = null
        if (claim?.offer?.source === source) claim = null
    }

    fun publicIdFor(source: Any): Int? = offer?.takeIf { it.source === source }?.id

    fun take(client: Any): Offer? {
        if (claim != null) return null
        val current = offer ?: return null
        if (!current.relinquish()) return null
        offer = null
        claim = Claim(client, current)
        return current
    }

    fun confirm(client: Any, id: Int): Boolean {
        val current = claim ?: return false
        if (current.client !== client || current.offer.id != id) return false
        current.ready = true
        return true
    }

    fun relinquishPrivate(client: Any) {
        val current = claim ?: return
        if (current.client !== client) return
        claim = null
        val released = current.offer
        if (current.ready && released.resume?.invoke() == true) offer = released
        else released.stop?.invoke()
    }

    fun finishPrivate(client: Any, id: Int? = null) {
        val current = claim ?: return
        if (current.client !== client || (id != null && current.offer.id != id)) return
        claim = null
        current.offer.stop?.invoke()
    }
}
