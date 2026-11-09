package dev.unifiedesim.unified_esim

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Wraps a [MethodChannel.Result] so it is answered exactly once, on the main
 * thread. Late or duplicate answers (a broadcast after a timeout, a second
 * resolution callback…) are dropped instead of crashing with
 * "Reply already submitted".
 */
internal class SingleReply(private val result: MethodChannel.Result) {
    private val answered = AtomicBoolean(false)

    val isAnswered: Boolean get() = answered.get()

    fun success(value: Any?) {
        if (!answered.compareAndSet(false, true)) return
        onMain { result.success(value) }
    }

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
    }

    companion object {
        val mainHandler = Handler(Looper.getMainLooper())
    }
}

/** Builders for the status maps decoded by `NativeInstallOutcome` in Dart. */
internal object Outcome {
    fun installed(platformCode: Int? = null): Map<String, Any?> =
        mapOf("status" to "installed", "platformCode" to platformCode)

    fun launched(handlerVerified: Boolean): Map<String, Any?> =
        mapOf("status" to "launched", "handlerVerified" to handlerVerified)

    fun verifyInSettings(platformCode: Int?, changeObserved: Boolean): Map<String, Any?> = mapOf(
        "status" to "verifyInSettings",
        "platformCode" to platformCode,
        "subscriptionChangeObserved" to changeObserved,
    )

    fun cancelled(platformCode: Int? = null): Map<String, Any?> =
        mapOf("status" to "cancelled", "platformCode" to platformCode)

    fun failed(
        errorCode: String,
        message: String,
        platformCode: Int? = null,
        detailedCode: Int? = null,
    ): Map<String, Any?> = mapOf(
        "status" to "failed",
        "errorCode" to errorCode,
        "message" to message,
        "platformCode" to platformCode,
        "detailedCode" to detailedCode,
    )

    fun unavailable(errorCode: String, message: String): Map<String, Any?> =
        mapOf("status" to "unavailable", "errorCode" to errorCode, "message" to message)
}

/** Wire names shared with Dart's `EsimErrorCode`. */
internal object ErrorCodes {
    const val UNSUPPORTED_DEVICE = "unsupportedDevice"
    const val UNSUPPORTED_OS_VERSION = "unsupportedOsVersion"
    const val EUICC_UNAVAILABLE = "euiccUnavailable"
    const val EUICC_DISABLED = "euiccDisabled"
    const val INVALID_ACTIVATION_CODE = "invalidActivationCode"
    const val INVALID_CONFIRMATION_CODE = "invalidConfirmationCode"
    const val CARRIER_PRIVILEGE_MISSING = "carrierPrivilegeMissing"
    const val CARRIER_LOCKED = "carrierLocked"
    const val INCOMPATIBLE_CARRIER = "incompatibleCarrier"
    const val INSUFFICIENT_MEMORY = "insufficientMemory"
    const val SMDP_OR_NETWORK = "smdpOrNetworkError"
    const val PROFILE_INSTALL_FAILED = "profileInstallFailed"
    const val OPERATION_BUSY = "operationBusy"
    const val RESOLUTION_FAILED = "resolutionFailed"
    const val NO_FOREGROUND_ACTIVITY = "noForegroundActivity"
    const val NO_HANDLER = "noHandler"
    const val LAUNCH_FAILED = "launchFailed"
    const val TIMEOUT = "timeout"
    const val ALREADY_IN_PROGRESS = "alreadyInProgress"
    const val PLATFORM_ERROR = "platformError"
}
