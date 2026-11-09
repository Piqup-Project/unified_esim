package dev.unifiedesim.unified_esim

import android.content.Context
import android.os.Build
import android.telephony.SubscriptionManager

/**
 * Detects whether subscriptions changed while a system eSIM flow was open.
 *
 * Two permission-light signals are combined:
 * 1. `OnSubscriptionsChangedListener`, which needs no permission. Android
 *    invokes it once immediately on registration; that first call is ignored.
 * 2. When the host app already holds READ_PHONE_STATE, a before/after
 *    comparison of active subscription IDs.
 *
 * A change is a hint, not proof: subscription records also change for
 * unrelated reasons. That is why callers report
 * `userFlowCompletedVerifyInSettings`, not `installed`.
 */
internal class SubscriptionChangeWatcher(
    private val context: Context,
    private val environment: EsimEnvironment,
) {
    private var manager: SubscriptionManager? = null
    private var listener: SubscriptionManager.OnSubscriptionsChangedListener? = null
    private var initialCallbackSeen = false
    private var listenerSawChange = false
    private var idsBefore: Set<Int>? = null

    fun start() {
        stop()
        initialCallbackSeen = false
        listenerSawChange = false
        idsBefore = environment.activeSubscriptionIdsIfPermitted()
        val subscriptionManager = try {
            context.getSystemService(SubscriptionManager::class.java)
        } catch (e: RuntimeException) {
            null
        } ?: return
        val callback = object : SubscriptionManager.OnSubscriptionsChangedListener() {
            override fun onSubscriptionsChanged() {
                if (!initialCallbackSeen) {
                    initialCallbackSeen = true
                    return
                }
                listenerSawChange = true
            }
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                subscriptionManager.addOnSubscriptionsChangedListener(context.mainExecutor, callback)
            } else {
                @Suppress("DEPRECATION")
                subscriptionManager.addOnSubscriptionsChangedListener(callback)
            }
            manager = subscriptionManager
            listener = callback
        } catch (e: RuntimeException) {
            // Listening is best-effort; verification then relies on the ID diff.
        }
    }

    /** Stops watching and reports whether a change was observed. */
    fun stop(): Boolean {
        val callback = listener
        if (callback != null) {
            try {
                manager?.removeOnSubscriptionsChangedListener(callback)
            } catch (e: RuntimeException) {
                // Already unregistered.
            }
        }
        listener = null
        manager = null
        val before = idsBefore
        val after = if (before != null) environment.activeSubscriptionIdsIfPermitted() else null
        val idsChanged = before != null && after != null && before != after
        return listenerSawChange || idsChanged
    }
}
