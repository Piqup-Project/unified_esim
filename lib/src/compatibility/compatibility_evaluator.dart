import 'package:flutter/foundation.dart' show immutable;

import '../ios/ios_device_registry.dart';
import '../models/esim_compatibility.dart';
import '../models/esim_error_code.dart';

/// How the iOS compatibility check decides.
enum IosCheckMode {
  /// Mode A, entitlement-free: the model registry plus simulator, Mac and
  /// region heuristics. CoreTelephony is not called.
  hardwareRegistry,

  /// Mode B: trust `CTCellularPlanProvisioning.supportsCellularPlan()`. Use
  /// only when the app holds `com.apple.CommCenter.fine-grained`
  /// (`public-cellular-plan`); without it the call always returns `false`.
  coreTelephony,

  /// Mode A, upgraded to "confirmed" when CoreTelephony returns `true`. A
  /// `false` from CoreTelephony never downgrades the registry verdict.
  combined,
}

/// Options for the iOS compatibility check.
@immutable
class IosCompatibilityOptions {
  /// Creates options.
  const IosCompatibilityOptions({
    this.mode = IosCheckMode.hardwareRegistry,
    this.includeModels = const {},
    this.excludeModels = const {},
    this.regionalRiskRegions = const {'CN', 'HK', 'MO'},
  });

  /// The decision mode.
  final IosCheckMode mode;

  /// Machine identifiers to treat as eSIM-capable (e.g. new releases).
  final Set<String> includeModels;

  /// Machine identifiers to treat as not capable. Wins over [includeModels].
  final Set<String> excludeModels;

  /// Region codes where dual-physical-SIM variants are sold; a supported
  /// verdict in these regions gets a low-confidence warning.
  final Set<String> regionalRiskRegions;

  /// Whether native code must call CoreTelephony.
  bool get queriesCoreTelephony => mode != IosCheckMode.hardwareRegistry;
}

/// Turns raw native diagnostics into an [EsimCompatibilityResult].
///
/// Pure and synchronous, so every rule is unit-testable.
abstract final class EsimCompatibilityEvaluator {
  /// Minimum Android API level with `EuiccManager` (Android 9).
  static const int minAndroidSdk = 28;

  /// Evaluates the map returned by the Android plugin.
  static EsimCompatibilityResult evaluateAndroid(Map<Object?, Object?> raw) {
    final diag = AndroidEsimDiagnostics.fromMap(raw);
    final warnings = <EsimCompatibilityWarning>{
      if (diag.isEmulator) EsimCompatibilityWarning.simulator,
      if (!diag.canStartEuiccActivation)
        EsimCompatibilityWarning.systemActivationUnavailable,
    };

    EsimCompatibilityStatus status({
      required bool? hardware,
      EsimSupportConfidence confidence = EsimSupportConfidence.confirmed,
    }) =>
        EsimCompatibilityStatus(
          platform: EsimPlatform.android,
          osVersion: 'API ${diag.sdkInt}',
          isOsSupported: diag.sdkInt >= minAndroidSdk,
          isHardwareSupported: hardware,
          isEuiccEnabled: diag.isEuiccEnabled,
          isSimulator: diag.isEmulator,
          confidence: confidence,
          warnings: Set.unmodifiable(warnings),
          android: diag,
        );

    if (diag.sdkInt < minAndroidSdk) {
      return EsimUnsupported(
        status(hardware: null),
        reason: EsimErrorCode.unsupportedOsVersion,
      );
    }
    if (!diag.hasEuiccFeature) {
      return EsimUnsupported(
        status(hardware: false),
        reason: EsimErrorCode.unsupportedDevice,
      );
    }
    if (!diag.euiccManagerAvailable) {
      return EsimUnsupported(
        status(hardware: true),
        reason: EsimErrorCode.euiccUnavailable,
      );
    }
    switch (diag.isEuiccEnabled) {
      case true:
        return EsimSupported(status(hardware: true));
      case false:
        warnings.add(EsimCompatibilityWarning.euiccDisabled);
        return EsimUnsupported(
          status(hardware: true),
          reason: EsimErrorCode.euiccDisabled,
        );
      case null:
        return EsimSupportUnknown(
          status(hardware: true, confidence: EsimSupportConfidence.low),
          message: diag.isEnabledError ?? 'EuiccManager.isEnabled() failed.',
        );
    }
  }

  /// Evaluates the map returned by the iOS plugin.
  static EsimCompatibilityResult evaluateIos(
    Map<Object?, Object?> raw, {
    IosCompatibilityOptions options = const IosCompatibilityOptions(),
    IosEsimDeviceRegistry registry = const IosEsimDeviceRegistry(),
  }) {
    final machine = (raw['machine'] as String?) ?? 'unknown';
    final isSimulator = raw['isSimulator'] == true;
    final isMac = raw['isIosAppOnMac'] == true;
    final simulated = raw['simulatorModelIdentifier'] as String?;
    final effectiveId =
        isSimulator && simulated != null && simulated.isNotEmpty
            ? simulated
            : machine;
    final systemVersion = (raw['systemVersion'] as String?) ?? '0';
    final region = (raw['regionCode'] as String?)?.toUpperCase();
    final ct = (raw['coreTelephony'] as Map<Object?, Object?>?) ?? const {};
    final ctQueried = ct['queried'] == true;
    final supportsPlan = ct['supportsCellularPlan'] as bool?;
    final linkSupported = raw['universalLinkSupported'] == true;

    final effectiveRegistry = IosEsimDeviceRegistry(
      additionalCapable: {
        ...registry.additionalCapable,
        ...options.includeModels,
      },
      additionalNotCapable: {
        ...registry.additionalNotCapable,
        ...options.excludeModels,
      },
      additionalNames: registry.additionalNames,
    );
    final device = effectiveRegistry.lookup(effectiveId);

    final warnings = <EsimCompatibilityWarning>{
      if (options.includeModels.contains(effectiveId) ||
          options.excludeModels.contains(effectiveId))
        EsimCompatibilityWarning.appOverride,
      if (!linkSupported) EsimCompatibilityWarning.universalLinkUnavailable,
    };

    final diagnostics = IosEsimDiagnostics(
      machineIdentifier: machine,
      effectiveModelIdentifier: effectiveId,
      device: device,
      systemVersion: systemVersion,
      isSimulator: isSimulator,
      isIosAppOnMac: isMac,
      regionCode: region,
      coreTelephonyQueried: ctQueried,
      supportsCellularPlan: supportsPlan,
      supportsEmbeddedSim: ct['supportsEmbeddedSim'] as bool?,
      universalLinkSupported: linkSupported,
    );
    final osSupported = _compareVersions(systemVersion, '12.1') >= 0;

    EsimCompatibilityStatus status(
      EsimSupportConfidence confidence, {
      required bool? hardware,
    }) =>
        EsimCompatibilityStatus(
          platform: EsimPlatform.ios,
          osVersion: systemVersion,
          isOsSupported: osSupported,
          isHardwareSupported: hardware,
          isSimulator: isSimulator,
          confidence: confidence,
          warnings: Set.unmodifiable(warnings),
          ios: diagnostics,
        );

    final hardware = switch (device.capability) {
      IosEsimCapability.capable => true,
      IosEsimCapability.notCapable => false,
      IosEsimCapability.unknown => null,
    };

    if (isMac) {
      warnings.add(EsimCompatibilityWarning.iosAppOnMac);
      return EsimUnsupported(
        status(EsimSupportConfidence.confirmed, hardware: false),
        reason: EsimErrorCode.unsupportedDevice,
      );
    }
    if (isSimulator) {
      warnings.add(EsimCompatibilityWarning.simulator);
      return EsimUnsupported(
        status(EsimSupportConfidence.confirmed, hardware: hardware),
        reason: EsimErrorCode.unsupportedDevice,
      );
    }
    if (!osSupported) {
      return EsimUnsupported(
        status(EsimSupportConfidence.confirmed, hardware: hardware),
        reason: EsimErrorCode.unsupportedOsVersion,
      );
    }

    // Mode A: the registry verdict.
    var verdict = device.capability;
    var confidence = device.isKnown
        ? EsimSupportConfidence.probable
        : EsimSupportConfidence.low;
    if (!device.isKnown && device.capability != IosEsimCapability.notCapable) {
      warnings.add(EsimCompatibilityWarning.unrecognizedDeviceModel);
    }

    // Mode B: CoreTelephony.
    if (options.queriesCoreTelephony && ctQueried) {
      if (supportsPlan == true) {
        verdict = IosEsimCapability.capable;
        confidence = EsimSupportConfidence.confirmed;
      } else {
        warnings.add(EsimCompatibilityWarning.coreTelephonyMayRequireEntitlement);
        if (options.mode == IosCheckMode.coreTelephony) {
          verdict = IosEsimCapability.notCapable;
          confidence = EsimSupportConfidence.probable;
        }
      }
    }

    // Regional dual-physical-SIM risk: identifiers cannot reveal the variant.
    if (verdict == IosEsimCapability.capable &&
        confidence != EsimSupportConfidence.confirmed &&
        !device.isEsimOnly &&
        region != null &&
        options.regionalRiskRegions.contains(region)) {
      warnings.add(EsimCompatibilityWarning.regionalDualPhysicalSimRisk);
      confidence = EsimSupportConfidence.low;
    }

    return switch (verdict) {
      IosEsimCapability.capable =>
        EsimSupported(status(confidence, hardware: true)),
      IosEsimCapability.notCapable => EsimUnsupported(
          status(confidence, hardware: false),
          reason: EsimErrorCode.unsupportedDevice,
        ),
      IosEsimCapability.unknown => EsimSupportUnknown(
          status(confidence, hardware: null),
          message: 'Model "$effectiveId" is not in the registry. Pass it in '
              'IosCompatibilityOptions.includeModels or excludeModels.',
        ),
    };
  }

  /// Compares dotted version strings numerically ("17.10" > "17.4").
  static int _compareVersions(String a, String b) {
    List<int> parts(String v) =>
        v.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final pa = parts(a);
    final pb = parts(b);
    for (var i = 0; i < 3; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }
}
