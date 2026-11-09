package dev.unifiedesim.unified_esim

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * Android side of `unified_esim`.
 *
 * Lifecycle rules (each one fixes a bug found in the audited packages):
 * - No `EuiccManager` hard casts; every framework lookup is null-safe.
 * - Every method call is answered exactly once ([SingleReply]).
 * - The Activity reference and the activity-result listener follow the
 *   [ActivityPluginBinding] and are released on every detach.
 * - Receivers, listeners and timeouts are released when a session ends or the
 *   engine detaches.
 */
class UnifiedEsimPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    ActivityAware,
    PluginRegistry.ActivityResultListener {

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var environment: EsimEnvironment? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var systemLpaSession: SystemLpaSession? = null
    private var directSession: DirectDownloadSession? = null

    private val activity: Activity? get() = activityBinding?.activity

    // region FlutterPlugin

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        environment = EsimEnvironment(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        systemLpaSession?.dispose()
        systemLpaSession = null
        directSession?.dispose()
        directSession = null
        environment = null
        appContext = null
    }

    // endregion

    // region ActivityAware

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = attach(binding)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = attach(binding)

    override fun onDetachedFromActivityForConfigChanges() = detach()

    override fun onDetachedFromActivity() = detach()

    private fun attach(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    private fun detach() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean = when (requestCode) {
        SystemLpaSession.REQUEST_CODE_ACTIVATION -> {
            systemLpaSession?.onActivityResult(resultCode)
            true
        }
        DirectDownloadSession.REQUEST_CODE_RESOLUTION -> {
            directSession?.onResolutionActivityResult(resultCode)
            true
        }
        else -> false
    }

    // endregion

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val env = environment
        val context = appContext
        if (env == null || context == null) {
            result.error(ErrorCodes.PLATFORM_ERROR, "unified_esim is detached from the engine.", null)
            return
        }
        val reply = SingleReply(result)
        try {
            when (call.method) {
                "getCompatibilityDiagnostics" -> reply.success(env.compatibilityDiagnostics())
                "getDeviceMetadata" ->
                    reply.success(env.deviceMetadata(call.argument<Boolean>("includeEid") ?: true))
                "openEsimSettings" -> reply.success(env.openEsimSettings(activity))
                "installViaUniversalLink" -> installViaUniversalLink(call, reply)
                "installViaSystemLpa" -> installViaSystemLpa(call, context, env, reply)
                "installViaDirectApi" -> installViaDirectApi(call, context, env, reply)
                else -> result.notImplemented()
            }
        } catch (e: RuntimeException) {
            // Never surface as notImplemented: report the real failure.
            reply.success(Outcome.failed(ErrorCodes.PLATFORM_ERROR, "${e.javaClass.simpleName}: ${e.message}"))
        }
    }

    private fun isBusy(): Boolean = systemLpaSession != null || directSession != null

    private fun progress(strategy: String, stage: String) {
        channel?.invokeMethod("onInstallProgress", mapOf("strategy" to strategy, "stage" to stage))
    }

    // region Strategy 1: OS provisioning link

    private fun installViaUniversalLink(call: MethodCall, reply: SingleReply) {
        val url = call.argument<String>("url")
        if (url == null || !url.startsWith("https://")) {
            reply.success(Outcome.failed(ErrorCodes.INVALID_ACTIVATION_CODE, "A https provisioning URL is required."))
            return
        }
        val requireNonBrowser = call.argument<Boolean>("requireNonBrowser") ?: true
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE)
        val enforced = requireNonBrowser && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        if (enforced) {
            // Throws ActivityNotFoundException when only browsers can handle
            // the link, so a browser hand-off is never reported as success.
            intent.addFlags(Intent.FLAG_ACTIVITY_REQUIRE_NON_BROWSER)
        }
        val launcher = activity
        try {
            if (launcher != null) {
                launcher.startActivity(intent)
            } else {
                appContext?.startActivity(Intent(intent).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            reply.success(Outcome.launched(handlerVerified = enforced))
        } catch (e: ActivityNotFoundException) {
            reply.success(
                Outcome.unavailable(
                    ErrorCodes.NO_HANDLER,
                    "No system eSIM installer handles the provisioning link " +
                        "(it needs a recent Google Play services).",
                ),
            )
        } catch (e: SecurityException) {
            reply.success(Outcome.failed(ErrorCodes.LAUNCH_FAILED, "Launching the link was refused: ${e.message}"))
        }
    }

    // endregion

    // region Strategy 2: system LPA UI

    private fun installViaSystemLpa(call: MethodCall, context: Context, env: EsimEnvironment, reply: SingleReply) {
        precondition(env)?.let { reply.success(it); return }
        if (isBusy()) {
            reply.success(Outcome.failed(ErrorCodes.ALREADY_IN_PROGRESS, "Another eSIM operation is running."))
            return
        }
        val foreground = activity
        if (foreground == null) {
            reply.success(Outcome.failed(ErrorCodes.NO_FOREGROUND_ACTIVITY, "The system eSIM flow needs an Activity."))
            return
        }
        val session = SystemLpaSession(
            context = context,
            environment = env,
            reply = reply,
            onProgress = { progress("systemLpa", it) },
            onFinished = { if (systemLpaSession === it) systemLpaSession = null },
        )
        systemLpaSession = session
        session.start(
            activity = foreground,
            useQrScanner = call.argument<Boolean>("useQrScanner") ?: true,
            fallbackToSettings = call.argument<Boolean>("fallbackToSettings") ?: true,
            timeoutMs = call.argument<Number>("timeoutMs")?.toLong() ?: DEFAULT_TIMEOUT_MS,
        )
    }

    // endregion

    // region Strategy 3: direct API

    private fun installViaDirectApi(call: MethodCall, context: Context, env: EsimEnvironment, reply: SingleReply) {
        precondition(env)?.let { reply.success(it); return }
        if (isBusy()) {
            reply.success(Outcome.failed(ErrorCodes.ALREADY_IN_PROGRESS, "Another eSIM operation is running."))
            return
        }
        val code = call.argument<String>("activationCode")
        if (code.isNullOrBlank()) {
            reply.success(Outcome.failed(ErrorCodes.INVALID_ACTIVATION_CODE, "The activation code is missing."))
            return
        }
        val manager = env.euiccManager()!!
        val session = DirectDownloadSession(
            context = context,
            manager = manager,
            reply = reply,
            activityProvider = { activity },
            callerHadCarrierPrivileges = env.hasCarrierPrivileges(),
            onProgress = { progress("directApi", it) },
            onFinished = { if (directSession === it) directSession = null },
        )
        directSession = session
        session.start(
            encodedActivationCode = code,
            confirmationCode = call.argument<String>("confirmationCode"),
            switchAfterDownload = call.argument<Boolean>("switchAfterDownload") ?: true,
            timeoutMs = call.argument<Number>("timeoutMs")?.toLong() ?: DEFAULT_TIMEOUT_MS,
        )
    }

    // endregion

    /** Returns an outcome when eSIM cannot be used at all, else `null`. */
    private fun precondition(env: EsimEnvironment): Map<String, Any?>? {
        if (env.sdkInt < Build.VERSION_CODES.P) {
            return Outcome.unavailable(ErrorCodes.UNSUPPORTED_OS_VERSION, "eSIM APIs need Android 9 (API 28).")
        }
        if (!env.hasEuiccFeature) {
            return Outcome.failed(ErrorCodes.UNSUPPORTED_DEVICE, "This device has no eSIM (FEATURE_TELEPHONY_EUICC).")
        }
        val manager = env.euiccManager()
            ?: return Outcome.unavailable(ErrorCodes.EUICC_UNAVAILABLE, "EuiccManager is unavailable.")
        val enabled = try {
            manager.isEnabled
        } catch (e: RuntimeException) {
            false
        }
        if (!enabled) {
            return Outcome.failed(
                ErrorCodes.EUICC_DISABLED,
                "Embedded subscriptions are disabled (for example by a carrier restriction).",
            )
        }
        return null
    }

    companion object {
        const val CHANNEL = "dev.unifiedesim/unified_esim"
        private const val DEFAULT_TIMEOUT_MS = 10 * 60 * 1000L
    }
}
