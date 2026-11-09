package dev.unifiedesim.unified_esim

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.telephony.euicc.EuiccManager

/**
 * Read-only access to the device's eSIM environment.
 *
 * Every framework lookup is null-safe: since Android 15, apps targeting SDK
 * 35+ get `null` from `getSystemService(EUICC_SERVICE)` on devices without
 * `FEATURE_TELEPHONY_EUICC`, and telephony getters can throw
 * `UnsupportedOperationException` when the matching feature is missing.
 */
internal class EsimEnvironment(private val context: Context) {

    val sdkInt: Int get() = Build.VERSION.SDK_INT

    val hasEuiccFeature: Boolean
        get() = sdkInt >= Build.VERSION_CODES.P &&
            safe(false) { context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY_EUICC) }

    /** `null` below API 28, without the eUICC feature, or when the framework returns `null`. */
    fun euiccManager(): EuiccManager? {
        if (sdkInt < Build.VERSION_CODES.P) return null
        return safe(null) { context.getSystemService(EuiccManager::class.java) }
    }

    fun telephonyManager(): TelephonyManager? =
        safe(null) { context.getSystemService(TelephonyManager::class.java) }

    fun hasCarrierPrivileges(): Boolean =
        safe(false) { telephonyManager()?.hasCarrierPrivileges() ?: false }

    fun canResolve(intent: Intent): Boolean = safe(false) {
        @Suppress("DEPRECATION")
        context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null
    }

    fun startActivationIntent(useQrScanner: Boolean): Intent? {
        if (sdkInt < Build.VERSION_CODES.R) return null
        return Intent(EuiccManager.ACTION_START_EUICC_ACTIVATION)
            .putExtra(EuiccManager.EXTRA_USE_QR_SCANNER, useQrScanner)
    }

    fun manageSubscriptionsIntent(): Intent? {
        if (sdkInt < Build.VERSION_CODES.P) return null
        return Intent(EuiccManager.ACTION_MANAGE_EMBEDDED_SUBSCRIPTIONS)
    }

    private val isEmulator: Boolean
        get() = Build.FINGERPRINT.startsWith("generic") ||
            Build.FINGERPRINT.contains("emulator") ||
            Build.HARDWARE == "goldfish" || Build.HARDWARE == "ranchu" ||
            Build.PRODUCT.contains("sdk")

    fun compatibilityDiagnostics(): Map<String, Any?> {
        val manager = euiccManager()
        var enabledError: String? = null
        val enabled: Boolean? = if (manager == null) null else try {
            manager.isEnabled
        } catch (e: RuntimeException) {
            enabledError = "${e.javaClass.simpleName}: ${e.message}"
            null
        }
        return mapOf(
            "platform" to "android",
            "sdkInt" to sdkInt,
            "hasEuiccFeature" to hasEuiccFeature,
            "euiccManagerAvailable" to (manager != null),
            "isEuiccEnabled" to enabled,
            "isEnabledError" to enabledError,
            "euiccOsVersion" to euiccOsVersion(manager),
            "hasCarrierPrivileges" to hasCarrierPrivileges(),
            "canStartEuiccActivation" to (startActivationIntent(true)?.let(::canResolve) ?: false),
            "canManageEmbeddedSubscriptions" to (manageSubscriptionsIntent()?.let(::canResolve) ?: false),
            "isEmulator" to isEmulator,
        )
    }

    private fun euiccOsVersion(manager: EuiccManager?): String? =
        safe(null) { manager?.euiccInfo?.osVersion }

    fun deviceMetadata(includeEid: Boolean): Map<String, Any?> {
        val manager = euiccManager()
        val telephony = telephonyManager()
        val privileged = hasCarrierPrivileges()

        var eid: String? = null
        var eidError: String? = null
        if (includeEid) {
            when {
                manager == null -> eidError = ErrorCodes.EUICC_UNAVAILABLE
                else -> try {
                    eid = manager.eid
                    if (eid == null && !privileged) eidError = ErrorCodes.CARRIER_PRIVILEGE_MISSING
                } catch (e: SecurityException) {
                    eidError = ErrorCodes.CARRIER_PRIVILEGE_MISSING
                } catch (e: RuntimeException) {
                    eidError = ErrorCodes.PLATFORM_ERROR
                }
            }
        }

        return mapOf(
            "platform" to "android",
            "eid" to eid,
            "eidError" to eidError,
            "euiccOsVersion" to euiccOsVersion(manager),
            "hasCarrierPrivileges" to privileged,
            "activeModemCount" to activeModemCount(telephony),
            "simOperatorName" to safe(null) { telephony?.simOperatorName },
            "simCountryIso" to safe(null) { telephony?.simCountryIso },
            "networkOperatorName" to safe(null) { telephony?.networkOperatorName },
            "networkCountryIso" to safe(null) { telephony?.networkCountryIso },
            "accessibleSubscriptions" to accessibleSubscriptions(),
        )
    }

    private fun activeModemCount(telephony: TelephonyManager?): Int? = safe(null) {
        if (telephony == null) {
            null
        } else if (sdkInt >= Build.VERSION_CODES.R) {
            telephony.activeModemCount
        } else {
            @Suppress("DEPRECATION")
            telephony.phoneCount
        }
    }

    /** Subscriptions this app holds carrier privileges for; no permission needed. */
    private fun accessibleSubscriptions(): List<Map<String, Any?>> {
        if (!hasEuiccFeature) return emptyList()
        return safe(emptyList()) {
            val manager = context.getSystemService(SubscriptionManager::class.java)
            manager?.accessibleSubscriptionInfoList.orEmpty().map { info ->
                mapOf(
                    "subscriptionId" to info.subscriptionId,
                    "displayName" to info.displayName?.toString(),
                    "carrierName" to info.carrierName?.toString(),
                    "countryIso" to info.countryIso,
                    "isEmbedded" to info.isEmbedded,
                )
            }
        }
    }

    /** IDs of active subscriptions, or `null` when READ_PHONE_STATE is not granted. */
    @SuppressLint("MissingPermission")
    fun activeSubscriptionIdsIfPermitted(): Set<Int>? {
        if (context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return null
        }
        return safe(null) {
            context.getSystemService(SubscriptionManager::class.java)
                ?.activeSubscriptionInfoList.orEmpty()
                .map { it.subscriptionId }
                .toSet()
        }
    }

    /**
     * Opens the most specific settings screen available and returns the
     * target's wire name (see Dart's `EsimSettingsTarget`).
     */
    fun openEsimSettings(activity: Activity?): String {
        val manager = euiccManager()
        val euiccEnabled = manager != null && safe(false) { manager.isEnabled }
        val candidates = buildList {
            // ACTION_MANAGE_EMBEDDED_SUBSCRIPTIONS finishes immediately with
            // RESULT_CANCELED when isEnabled() is false, so only use it then.
            if (euiccEnabled) manageSubscriptionsIntent()?.let { add("embeddedSubscriptions" to it) }
            add("networkOperatorSettings" to Intent(Settings.ACTION_NETWORK_OPERATOR_SETTINGS))
            add("wirelessSettings" to Intent(Settings.ACTION_WIRELESS_SETTINGS))
            add("systemSettings" to Intent(Settings.ACTION_SETTINGS))
        }
        for ((target, intent) in candidates) {
            if (launch(activity, intent)) return target
        }
        return "none"
    }

    /** Starts [intent] from [activity], or from the application context as a new task. */
    fun launch(activity: Activity?, intent: Intent): Boolean = try {
        if (activity != null) {
            activity.startActivity(intent)
        } else {
            context.startActivity(Intent(intent).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        true
    } catch (e: ActivityNotFoundException) {
        false
    } catch (e: SecurityException) {
        false
    }

    private inline fun <T> safe(fallback: T, block: () -> T): T = try {
        block()
    } catch (e: RuntimeException) {
        fallback
    }
}
