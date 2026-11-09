package dev.unifiedesim.unified_esim

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent

/**
 * Opens the system LPA UI and waits for the user to come back.
 *
 * `ACTION_START_EUICC_ACTIVATION` (Android 11+) is documented as a carrier-app
 * action: the LPA "needs to check if caller's package name is allowed", and
 * `RESULT_CANCELED` means "treat as if the user pressed back". Because a
 * back-press after a completed install looks the same, `RESULT_CANCELED` is
 * never trusted on its own: subscription changes are watched during the flow,
 * and a change turns the result into `verifyInSettings`. This applies on every
 * API level.
 *
 * When the activation intent is unavailable or refused, the eSIM settings
 * screen (`ACTION_MANAGE_EMBEDDED_SUBSCRIPTIONS`) is opened instead if allowed;
 * its result code carries no meaning, so only the change signal is used.
 */
internal class SystemLpaSession(
    context: Context,
    private val environment: EsimEnvironment,
    private val reply: SingleReply,
    private val onProgress: (String) -> Unit,
    private val onFinished: (SystemLpaSession) -> Unit,
) {
    private val watcher = SubscriptionChangeWatcher(context, environment)
    private var usingSettingsScreen = false
    private var finished = false
    private val timeoutRunnable = Runnable {
        finishWith(Outcome.failed(ErrorCodes.TIMEOUT, "The system eSIM flow did not return before the timeout."))
    }

    fun start(activity: Activity, useQrScanner: Boolean, fallbackToSettings: Boolean, timeoutMs: Long) {
        val activation = environment.startActivationIntent(useQrScanner)
        if (activation != null && environment.canResolve(activation)) {
            if (launch(activity, activation, timeoutMs)) return
            // The LPA refused this caller (SecurityException) or vanished.
        }
        if (!fallbackToSettings) {
            finishWith(
                Outcome.unavailable(
                    if (activation == null) ErrorCodes.UNSUPPORTED_OS_VERSION else ErrorCodes.NO_HANDLER,
                    if (activation == null) {
                        "ACTION_START_EUICC_ACTIVATION needs Android 11 (API 30)."
                    } else {
                        "No system LPA accepted ACTION_START_EUICC_ACTIVATION from this app."
                    },
                ),
            )
            return
        }
        val settings = environment.manageSubscriptionsIntent()
        if (settings != null && environment.canResolve(settings)) {
            usingSettingsScreen = true
            if (launch(activity, settings, timeoutMs)) return
        }
        finishWith(Outcome.unavailable(ErrorCodes.NO_HANDLER, "No system eSIM screen could be opened."))
    }

    private fun launch(activity: Activity, intent: Intent, timeoutMs: Long): Boolean = try {
        watcher.start()
        activity.startActivityForResult(intent, REQUEST_CODE_ACTIVATION)
        SingleReply.mainHandler.postDelayed(timeoutRunnable, timeoutMs)
        onProgress(if (usingSettingsScreen) "awaitingSettingsScreen" else "awaitingUserFlow")
        true
    } catch (e: ActivityNotFoundException) {
        watcher.stop()
        false
    } catch (e: SecurityException) {
        watcher.stop()
        false
    }

    /** Called from the plugin's activity-result listener. */
    fun onActivityResult(resultCode: Int) {
        if (finished) return
        val changed = watcher.stop()
        val outcome = when {
            !usingSettingsScreen && resultCode == Activity.RESULT_OK -> Outcome.installed(resultCode)
            changed -> Outcome.verifyInSettings(resultCode, changeObserved = true)
            resultCode == Activity.RESULT_CANCELED || usingSettingsScreen -> Outcome.cancelled(resultCode)
            else -> Outcome.failed(
                ErrorCodes.PROFILE_INSTALL_FAILED,
                "The system LPA returned result code $resultCode.",
                resultCode,
            )
        }
        finishWith(outcome)
    }

    /** Releases resources without answering (engine detached). */
    fun dispose() {
        finished = true
        SingleReply.mainHandler.removeCallbacks(timeoutRunnable)
        watcher.stop()
    }

    private fun finishWith(outcome: Map<String, Any?>) {
        if (finished) return
        finished = true
        SingleReply.mainHandler.removeCallbacks(timeoutRunnable)
        watcher.stop()
        reply.success(outcome)
        onFinished(this)
    }

    companion object {
        const val REQUEST_CODE_ACTIVATION = 0x0E51
    }
}
