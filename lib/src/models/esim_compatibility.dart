import 'package:flutter/foundation.dart' show immutable;

import '../ios/ios_device_registry.dart';
import 'esim_error_code.dart';

/// The platform a result describes.
enum EsimPlatform {
  /// Android.
  android,

  /// iOS / iPadOS.
  ios,

  /// Any other platform (always unsupported).
  other,
}

/// How much a compatibility verdict can be trusted.
enum EsimSupportConfidence {
  /// Reported by an authoritative OS API: Android `EuiccManager.isEnabled()`,
  /// or iOS `supportsCellularPlan()` in an entitled app.
  confirmed,

  /// Inferred from a known device model (iOS registry) or app override.
  probable,

  /// A best guess: an unrecognized newer model, or a regional-variant risk.
  low,
}

/// Non-fatal observations attached to a compatibility check.
enum EsimCompatibilityWarning {
  /// The device region is CN, HK or MO, where many iPhone models are sold as
  /// dual-physical-SIM variants without eSIM. Model identifiers cannot tell
  /// these apart, so this is a heuristic based on the user's region setting.
  regionalDualPhysicalSimRisk,

  /// The model identifier is not in the registry; the verdict is inferred.
  unrecognizedDeviceModel,

  /// Running in the iOS Simulator or Android emulator: eSIM cannot be
  /// installed here.
  simulator,

  /// An iPhone/iPad app running on a Mac: eSIM cannot be installed here.
  iosAppOnMac,

  /// CoreTelephony was queried and returned `false`. Without the
  /// `com.apple.CommCenter.fine-grained` entitlement it always does, so this
  /// says nothing about the hardware.
  coreTelephonyMayRequireEntitlement,

  /// eSIM hardware exists but `EuiccManager.isEnabled()` is false, e.g. a
  /// carrier restriction from an inserted physical SIM.
  euiccDisabled,

  /// The verdict comes from an app-supplied include/exclude override.
  appOverride,

  /// iOS below 17.4: the Universal Link install strategy is unavailable.
  universalLinkUnavailable,

  /// Android below 11, or no system activity for
  /// `ACTION_START_EUICC_ACTIVATION`: the system-LPA strategy will fall back
  /// to the eSIM settings screen.
  systemActivationUnavailable,
}

/// Raw Android facts behind a compatibility verdict.
@immutable
class AndroidEsimDiagnostics {
  /// Creates Android diagnostics.
  const AndroidEsimDiagnostics({
    required this.sdkInt,
    required this.hasEuiccFeature,
    required this.euiccManagerAvailable,
    this.isEuiccEnabled,
    this.isEnabledError,
    this.euiccOsVersion,
    this.hasCarrierPrivileges = false,
    this.canStartEuiccActivation = false,
    this.canManageEmbeddedSubscriptions = false,
    this.isEmulator = false,
  });

  /// Decodes the map sent by the Android plugin.
  factory AndroidEsimDiagnostics.fromMap(Map<Object?, Object?> map) =>
      AndroidEsimDiagnostics(
        sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
        hasEuiccFeature: map['hasEuiccFeature'] == true,
        euiccManagerAvailable: map['euiccManagerAvailable'] == true,
        isEuiccEnabled: map['isEuiccEnabled'] as bool?,
        isEnabledError: map['isEnabledError'] as String?,
        euiccOsVersion: map['euiccOsVersion'] as String?,
        hasCarrierPrivileges: map['hasCarrierPrivileges'] == true,
        canStartEuiccActivation: map['canStartEuiccActivation'] == true,
        canManageEmbeddedSubscriptions:
            map['canManageEmbeddedSubscriptions'] == true,
        isEmulator: map['isEmulator'] == true,
      );

  /// `Build.VERSION.SDK_INT`.
  final int sdkInt;

  /// `PackageManager.hasSystemFeature(FEATURE_TELEPHONY_EUICC)`.
  final bool hasEuiccFeature;

  /// Whether `getSystemService(EuiccManager)` returned an instance.
  final bool euiccManagerAvailable;

  /// `EuiccManager.isEnabled()`, or `null` if it could not be queried.
  final bool? isEuiccEnabled;

  /// The exception message if `isEnabled()` threw.
  final String? isEnabledError;

  /// `EuiccInfo.getOsVersion()`, if available.
  final String? euiccOsVersion;

  /// `TelephonyManager.hasCarrierPrivileges()` for the default subscription.
  final bool hasCarrierPrivileges;

  /// Whether a system activity resolves `ACTION_START_EUICC_ACTIVATION`.
  final bool canStartEuiccActivation;

  /// Whether a system activity resolves `ACTION_MANAGE_EMBEDDED_SUBSCRIPTIONS`.
  final bool canManageEmbeddedSubscriptions;

  /// Heuristic emulator detection (`Build.FINGERPRINT`/`HARDWARE`).
  final bool isEmulator;
}

/// Raw iOS facts behind a compatibility verdict.
@immutable
class IosEsimDiagnostics {
  /// Creates iOS diagnostics.
  const IosEsimDiagnostics({
    required this.machineIdentifier,
    required this.effectiveModelIdentifier,
    required this.device,
    required this.systemVersion,
    this.isSimulator = false,
    this.isIosAppOnMac = false,
    this.regionCode,
    this.coreTelephonyQueried = false,
    this.supportsCellularPlan,
    this.supportsEmbeddedSim,
    this.universalLinkSupported = false,
  });

  /// `utsname.machine`, e.g. `iPhone17,3` (or `arm64` in the Simulator).
  final String machineIdentifier;

  /// The identifier used for the registry lookup: the simulated model in the
  /// Simulator (`SIMULATOR_MODEL_IDENTIFIER`), otherwise [machineIdentifier].
  final String effectiveModelIdentifier;

  /// The registry entry for [effectiveModelIdentifier].
  final IosDeviceInfo device;

  /// `UIDevice.current.systemVersion`.
  final String systemVersion;

  /// Running in the iOS Simulator.
  final bool isSimulator;

  /// `ProcessInfo.isiOSAppOnMac`.
  final bool isIosAppOnMac;

  /// The user's region setting (`Locale.current.region`), e.g. `CN`.
  final String? regionCode;

  /// Whether Mode B (CoreTelephony) was queried.
  final bool coreTelephonyQueried;

  /// `CTCellularPlanProvisioning.supportsCellularPlan()` (Mode B only).
  final bool? supportsCellularPlan;

  /// `CTCellularPlanProvisioning.supportsEmbeddedSIM` (iOS 16+, Mode B only).
  final bool? supportsEmbeddedSim;

  /// Whether the Apple Universal Link install is available (iOS 17.4+).
  final bool universalLinkSupported;
}

/// The rich diagnostic object behind every [EsimCompatibilityResult].
@immutable
class EsimCompatibilityStatus {
  /// Creates a status.
  const EsimCompatibilityStatus({
    required this.platform,
    required this.osVersion,
    required this.isOsSupported,
    required this.confidence,
    this.isHardwareSupported,
    this.isEuiccEnabled,
    this.isSimulator = false,
    this.warnings = const {},
    this.android,
    this.ios,
  });

  /// The platform described.
  final EsimPlatform platform;

  /// Android SDK level or iOS version string.
  final String osVersion;

  /// Whether the OS version can use eSIM at all (Android 9+, iOS 12.1+).
  final bool isOsSupported;

  /// Whether the device has eSIM hardware; `null` when it cannot be known.
  final bool? isHardwareSupported;

  /// Whether embedded subscriptions are currently enabled (Android only).
  final bool? isEuiccEnabled;

  /// Whether this is a simulator/emulator.
  final bool isSimulator;

  /// How much to trust the verdict.
  final EsimSupportConfidence confidence;

  /// Observations that qualify the verdict.
  final Set<EsimCompatibilityWarning> warnings;

  /// Android raw facts, on Android.
  final AndroidEsimDiagnostics? android;

  /// iOS raw facts, on iOS.
  final IosEsimDiagnostics? ios;
}

/// The result of `UnifiedEsim.checkCompatibility`.
@immutable
sealed class EsimCompatibilityResult {
  const EsimCompatibilityResult(this.status);

  /// The full diagnostics.
  final EsimCompatibilityStatus status;

  /// Whether eSIM appears usable (see [EsimCompatibilityStatus.confidence]).
  bool get isSupported => this is EsimSupported;
}

/// The device appears able to use eSIM.
final class EsimSupported extends EsimCompatibilityResult {
  /// Creates a supported result.
  const EsimSupported(super.status);

  @override
  String toString() => 'EsimSupported(${status.platform.name}, '
      '${status.confidence.name}, warnings: ${status.warnings.map((w) => w.name)})';
}

/// The device cannot use eSIM right now.
final class EsimUnsupported extends EsimCompatibilityResult {
  /// Creates an unsupported result.
  const EsimUnsupported(super.status, {required this.reason});

  /// Why: [EsimErrorCode.unsupportedDevice], [EsimErrorCode.unsupportedOsVersion],
  /// [EsimErrorCode.euiccUnavailable] or [EsimErrorCode.euiccDisabled].
  final EsimErrorCode reason;

  @override
  String toString() => 'EsimUnsupported(${status.platform.name}, ${reason.name}, '
      '${status.confidence.name})';
}

/// Support could not be determined.
final class EsimSupportUnknown extends EsimCompatibilityResult {
  /// Creates an unknown result.
  const EsimSupportUnknown(super.status, {this.message});

  /// Why the verdict is unknown.
  final String? message;

  @override
  String toString() => 'EsimSupportUnknown(${status.platform.name}: $message)';
}
