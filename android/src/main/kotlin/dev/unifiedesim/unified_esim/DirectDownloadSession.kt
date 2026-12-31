package dev.unifiedesim.unified_esim

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.telephony.euicc.DownloadableSubscription
import android.telephony.euicc.EuiccManager
import java.util.UUID

/**
 * One `EuiccManager.downloadSubscription` call, including user-consent
 * resolution.
 *
 * Works only when the caller is authorized for the profile (carrier privileges
 * per the profile's metadata, or the privileged WRITE_EMBEDDED_SUBSCRIPTIONS
 * permission). `EMBEDDED_SUBSCRIPTION_RESULT_RESOLVABLE_ERROR` covers what the
 * user can resolve on a system screen (consent for the currently active
 * subscription, entering a confirmation code); it cannot grant access to the
 * profile being downloaded.
 */
internal class DirectDownloadSession(
    private val context: Context,
    private val manager: EuiccManager,
    private val reply: SingleReply,
    private val activityProvider: () -> Activity?,
    private val callerHadCarrierPrivileges: Boolean,
    private val onProgress: (String) -> Unit,
    private val onFinished: (DirectDownloadSession) -> Unit,
) {
    private val action = "${context.packageName}.unified_esim.DOWNLOAD_RESULT.${UUID.randomUUID()}"
    private var receiverRegistered = false
    private var resolutionCount = 0
    private var finished = false
    private val timeoutRunnable = Runnable {
        finish(Outcome.failed(ErrorCodes.TIMEOUT, "No download result before the timeout."))
    }
    private val resolutionDismissedRunnable = Runnable {
        finish(Outcome.cancelled())
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(receiverContext: Context, intent: Intent) {
            if (intent.action != action) return
            handleResult(resultCode, intent)
        }
    }

    fun start(encodedActivationCode: String, confirmationCode: String?, switchAfterDownload: Boolean, timeoutMs: Long) {
        val subscription = try {
            buildSubscription(encodedActivationCode, confirmationCode)
        } catch (e: RuntimeException) {
            finish(Outcome.failed(ErrorCodes.INVALID_ACTIVATION_CODE, "Invalid activation code: ${e.message}"))
            return
        }
        try {
            registerReceiver()
            SingleReply.mainHandler.postDelayed(timeoutRunnable, timeoutMs)
            onProgress("downloading")
            manager.downloadSubscription(subscription, switchAfterDownload, newCallbackIntent())
        } catch (e: SecurityException) {
            finish(
                Outcome.unavailable(
                    ErrorCodes.CARRIER_PRIVILEGE_MISSING,
                    "downloadSubscription was refused: ${e.message}",
                ),
            )
        } catch (e: RuntimeException) {
            finish(Outcome.failed(ErrorCodes.PLATFORM_ERROR, "downloadSubscription failed: ${e.message}"))
        }
    }

    private fun buildSubscription(code: String, confirmationCode: String?): DownloadableSubscription {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val builder = DownloadableSubscription.Builder(code)
            if (!confirmationCode.isNullOrEmpty()) builder.setConfirmationCode(confirmationCode)
            return builder.build()
        }
        // Android 9-11: the public SDK cannot attach a confirmation code.
        // DownloadableSubscription.Builder is API 31, and the older setter is a
        // hidden framework method that is absent from android.jar. When the
        // SM-DP+ requires a code, the download comes back as a resolvable
        // error and the system's own screen asks the user for it (see
        // startResolution), so a code supplied by the app is not used here.
        return DownloadableSubscription.forActivationCode(code)
    }

    private fun registerReceiver() {
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            // The PendingIntent is sent with this app's identity, so a
            // not-exported receiver still receives it.
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            // Exported by default before API 33; the random action makes the
            // broadcast unguessable to other apps.
            context.registerReceiver(receiver, filter)
        }
        receiverRegistered = true
    }

    private fun newCallbackIntent(): PendingIntent {
        // Explicit package: Android 14 forbids mutable PendingIntents wrapping
        // implicit intents. Mutable: the LPA fills in the result extras.
        val intent = Intent(action).setPackage(context.packageName)
        val mutability = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        return PendingIntent.getBroadcast(
            context,
            nextRequestCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutability,
        )
    }

    private fun handleResult(resultCode: Int, intent: Intent) {
        SingleReply.mainHandler.removeCallbacks(resolutionDismissedRunnable)
        val detailed = intent.getIntExtra(EuiccManager.EXTRA_EMBEDDED_SUBSCRIPTION_DETAILED_CODE, 0)
        when (resultCode) {
            EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_OK -> finish(Outcome.installed(resultCode))
            EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_RESOLVABLE_ERROR -> startResolution(intent, detailed)
            EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_ERROR -> finish(mapError(intent, detailed))
            else -> finish(
                Outcome.failed(ErrorCodes.PLATFORM_ERROR, "Unexpected result code $resultCode.", resultCode, detailed),
            )
        }
    }

    private fun startResolution(resultIntent: Intent, detailed: Int) {
        val activity = activityProvider()
        if (activity == null) {
            finish(
                Outcome.failed(
                    ErrorCodes.NO_FOREGROUND_ACTIVITY,
                    "User consent is required but no Activity is attached.",
                    EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_RESOLVABLE_ERROR,
                    detailed,
                ),
            )
            return
        }
        if (++resolutionCount > MAX_RESOLUTIONS) {
            finish(
                Outcome.failed(
                    ErrorCodes.RESOLUTION_FAILED,
                    "The LPA kept asking for resolution ($MAX_RESOLUTIONS rounds).",
                    EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_RESOLVABLE_ERROR,
                    detailed,
                ),
            )
            return
        }
        try {
            onProgress("resolutionStarted")
            manager.startResolutionActivity(activity, REQUEST_CODE_RESOLUTION, resultIntent, newCallbackIntent())
        } catch (e: RuntimeException) {
            finish(
                Outcome.failed(
                    ErrorCodes.RESOLUTION_FAILED,
                    "startResolutionActivity failed: ${e.message}",
                    EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_RESOLVABLE_ERROR,
                    detailed,
                ),
            )
        }
    }

    /**
     * The resolution screen closed. The LPA normally reports through the
     * callback intent; if it doesn't within a grace period after the user
     * dismissed the screen, treat it as a cancellation.
     */
    fun onResolutionActivityResult(resultCode: Int) {
        if (finished) return
        if (resultCode == Activity.RESULT_CANCELED) {
            SingleReply.mainHandler.postDelayed(resolutionDismissedRunnable, RESOLUTION_GRACE_MS)
        }
    }

    private fun mapError(intent: Intent, detailed: Int): Map<String, Any?> {
        val errorCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            intent.getIntExtra(EuiccManager.EXTRA_EMBEDDED_SUBSCRIPTION_ERROR_CODE, 0)
        } else {
            0
        }
        val mapped = mapEuiccError(errorCode)
        if (mapped != null) {
            return Outcome.failed(mapped, "eUICC error $errorCode.", errorCode, detailed)
        }
        // No specific code: AOSP reports a bare ERROR when the caller is not
        // authorized for the profile per its metadata.
        return if (!callerHadCarrierPrivileges) {
            Outcome.failed(
                ErrorCodes.CARRIER_PRIVILEGE_MISSING,
                "Download refused. Apps need carrier privileges for this profile to use the direct API.",
                EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_ERROR,
                detailed,
            )
        } else {
            Outcome.failed(
                ErrorCodes.PLATFORM_ERROR,
                "The download failed (detailed code $detailed).",
                EuiccManager.EMBEDDED_SUBSCRIPTION_RESULT_ERROR,
                detailed,
            )
        }
    }

    /** Releases resources without answering (engine detached). */
    fun dispose() {
        finished = true
        cleanup()
    }

    private fun finish(outcome: Map<String, Any?>) {
        if (finished) return
        finished = true
        cleanup()
        reply.success(outcome)
        onFinished(this)
    }

    private fun cleanup() {
        SingleReply.mainHandler.removeCallbacks(timeoutRunnable)
        SingleReply.mainHandler.removeCallbacks(resolutionDismissedRunnable)
        if (receiverRegistered) {
            receiverRegistered = false
            try {
                context.unregisterReceiver(receiver)
            } catch (e: IllegalArgumentException) {
                // Already unregistered.
            }
        }
    }

    companion object {
        const val REQUEST_CODE_RESOLUTION = 0x0E52
        private const val MAX_RESOLUTIONS = 3
        private const val RESOLUTION_GRACE_MS = 5_000L
        private var requestCodeSeed = 0x0E5100

        private fun nextRequestCode(): Int = ++requestCodeSeed

        /** Maps `EuiccManager.ERROR_*` (API 30+) to Dart `EsimErrorCode` wire names. */
        fun mapEuiccError(code: Int): String? = when (code) {
            EuiccManager.ERROR_CARRIER_LOCKED -> ErrorCodes.CARRIER_LOCKED
            EuiccManager.ERROR_INVALID_ACTIVATION_CODE,
            EuiccManager.ERROR_ADDRESS_MISSING,
            EuiccManager.ERROR_NO_PROFILES_AVAILABLE -> ErrorCodes.INVALID_ACTIVATION_CODE
            EuiccManager.ERROR_INVALID_CONFIRMATION_CODE -> ErrorCodes.INVALID_CONFIRMATION_CODE
            EuiccManager.ERROR_INCOMPATIBLE_CARRIER -> ErrorCodes.INCOMPATIBLE_CARRIER
            EuiccManager.ERROR_EUICC_INSUFFICIENT_MEMORY -> ErrorCodes.INSUFFICIENT_MEMORY
            EuiccManager.ERROR_TIME_OUT,
            EuiccManager.ERROR_CONNECTION_ERROR,
            EuiccManager.ERROR_INVALID_RESPONSE,
            EuiccManager.ERROR_CERTIFICATE_ERROR -> ErrorCodes.SMDP_OR_NETWORK
            EuiccManager.ERROR_EUICC_MISSING -> ErrorCodes.EUICC_UNAVAILABLE
            EuiccManager.ERROR_OPERATION_BUSY -> ErrorCodes.OPERATION_BUSY
            EuiccManager.ERROR_UNSUPPORTED_VERSION,
            EuiccManager.ERROR_SIM_MISSING,
            EuiccManager.ERROR_INSTALL_PROFILE,
            EuiccManager.ERROR_DISALLOWED_BY_PPR,
            EuiccManager.ERROR_INVALID_PORT -> ErrorCodes.PROFILE_INSTALL_FAILED
            else -> null
        }
    }
}
