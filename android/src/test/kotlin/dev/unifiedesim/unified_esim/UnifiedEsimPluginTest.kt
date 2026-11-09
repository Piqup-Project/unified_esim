package dev.unifiedesim.unified_esim

import android.telephony.euicc.EuiccManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.isNull
import org.mockito.Mockito
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/*
 * JVM unit tests for logic that does not need a device. Run them with
 * `./gradlew testDebugUnitTest` from `example/android/`.
 */
internal class UnifiedEsimPluginTest {
    @Test
    fun mapEuiccError_mapsEveryDocumentedCode() {
        val expected = mapOf(
            EuiccManager.ERROR_CARRIER_LOCKED to ErrorCodes.CARRIER_LOCKED,
            EuiccManager.ERROR_INVALID_ACTIVATION_CODE to ErrorCodes.INVALID_ACTIVATION_CODE,
            EuiccManager.ERROR_ADDRESS_MISSING to ErrorCodes.INVALID_ACTIVATION_CODE,
            EuiccManager.ERROR_NO_PROFILES_AVAILABLE to ErrorCodes.INVALID_ACTIVATION_CODE,
            EuiccManager.ERROR_INVALID_CONFIRMATION_CODE to ErrorCodes.INVALID_CONFIRMATION_CODE,
            EuiccManager.ERROR_INCOMPATIBLE_CARRIER to ErrorCodes.INCOMPATIBLE_CARRIER,
            EuiccManager.ERROR_EUICC_INSUFFICIENT_MEMORY to ErrorCodes.INSUFFICIENT_MEMORY,
            EuiccManager.ERROR_TIME_OUT to ErrorCodes.SMDP_OR_NETWORK,
            EuiccManager.ERROR_CONNECTION_ERROR to ErrorCodes.SMDP_OR_NETWORK,
            EuiccManager.ERROR_INVALID_RESPONSE to ErrorCodes.SMDP_OR_NETWORK,
            EuiccManager.ERROR_CERTIFICATE_ERROR to ErrorCodes.SMDP_OR_NETWORK,
            EuiccManager.ERROR_EUICC_MISSING to ErrorCodes.EUICC_UNAVAILABLE,
            EuiccManager.ERROR_OPERATION_BUSY to ErrorCodes.OPERATION_BUSY,
            EuiccManager.ERROR_UNSUPPORTED_VERSION to ErrorCodes.PROFILE_INSTALL_FAILED,
            EuiccManager.ERROR_SIM_MISSING to ErrorCodes.PROFILE_INSTALL_FAILED,
            EuiccManager.ERROR_INSTALL_PROFILE to ErrorCodes.PROFILE_INSTALL_FAILED,
            EuiccManager.ERROR_DISALLOWED_BY_PPR to ErrorCodes.PROFILE_INSTALL_FAILED,
            EuiccManager.ERROR_INVALID_PORT to ErrorCodes.PROFILE_INSTALL_FAILED,
        )
        for ((code, wire) in expected) {
            assertEquals(wire, DirectDownloadSession.mapEuiccError(code), "code $code")
        }
        assertNull(DirectDownloadSession.mapEuiccError(0))
    }

    @Test
    fun onMethodCall_beforeEngineAttach_reportsTypedError() {
        val plugin = UnifiedEsimPlugin()
        val result: MethodChannel.Result = Mockito.mock(MethodChannel.Result::class.java)

        plugin.onMethodCall(MethodCall("getCompatibilityDiagnostics", null), result)

        Mockito.verify(result).error(Mockito.eq(ErrorCodes.PLATFORM_ERROR), anyString(), isNull())
    }
}
