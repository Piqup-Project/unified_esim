import 'package:flutter_test/flutter_test.dart';
import 'package:unified_esim/unified_esim.dart';

Map<String, Object?> android({
  int sdkInt = 36,
  bool feature = true,
  bool manager = true,
  bool? enabled = true,
  String? enabledError,
  bool canStartActivation = true,
  bool emulator = false,
}) =>
    {
      'platform': 'android',
      'sdkInt': sdkInt,
      'hasEuiccFeature': feature,
      'euiccManagerAvailable': manager,
      'isEuiccEnabled': enabled,
      'isEnabledError': enabledError,
      'euiccOsVersion': '2.2.0',
      'hasCarrierPrivileges': false,
      'canStartEuiccActivation': canStartActivation,
      'canManageEmbeddedSubscriptions': true,
      'isEmulator': emulator,
    };

Map<String, Object?> ios({
  String machine = 'iPhone17,3',
  String systemVersion = '18.2',
  bool simulator = false,
  String? simulatedModel,
  bool mac = false,
  String? region = 'US',
  bool linkSupported = true,
  bool ctQueried = false,
  bool? supportsCellularPlan,
}) =>
    {
      'platform': 'ios',
      'machine': machine,
      'systemVersion': systemVersion,
      'isSimulator': simulator,
      'simulatorModelIdentifier': ?simulatedModel,
      'isIosAppOnMac': mac,
      'regionCode': ?region,
      'universalLinkSupported': linkSupported,
      'coreTelephony': {
        'queried': ctQueried,
        'supportsCellularPlan': ?supportsCellularPlan,
      },
    };

void main() {
  group('Android', () {
    test('enabled eUICC is supported with confirmed confidence', () {
      final result = EsimCompatibilityEvaluator.evaluateAndroid(android());
      expect(result, isA<EsimSupported>());
      expect(result.status.confidence, EsimSupportConfidence.confirmed);
      expect(result.status.isHardwareSupported, isTrue);
      expect(result.status.isEuiccEnabled, isTrue);
      expect(result.status.android!.euiccOsVersion, '2.2.0');
      expect(result.status.warnings, isEmpty);
    });

    test('API < 28 is unsupportedOsVersion', () {
      final result =
          EsimCompatibilityEvaluator.evaluateAndroid(android(sdkInt: 27));
      expect(
        result,
        isA<EsimUnsupported>()
            .having((r) => r.reason, 'reason', EsimErrorCode.unsupportedOsVersion),
      );
      expect(result.status.isOsSupported, isFalse);
    });

    test('missing FEATURE_TELEPHONY_EUICC is unsupportedDevice', () {
      final result = EsimCompatibilityEvaluator.evaluateAndroid(
        android(feature: false, manager: false, enabled: null),
      );
      expect(
        result,
        isA<EsimUnsupported>()
            .having((r) => r.reason, 'reason', EsimErrorCode.unsupportedDevice),
      );
      expect(result.status.isHardwareSupported, isFalse);
    });

    test('null EuiccManager despite the feature is euiccUnavailable', () {
      final result = EsimCompatibilityEvaluator.evaluateAndroid(
        android(manager: false, enabled: null),
      );
      expect(
        result,
        isA<EsimUnsupported>()
            .having((r) => r.reason, 'reason', EsimErrorCode.euiccUnavailable),
      );
    });

    test('disabled eUICC is unsupported with a warning, hardware present', () {
      final result =
          EsimCompatibilityEvaluator.evaluateAndroid(android(enabled: false));
      expect(
        result,
        isA<EsimUnsupported>()
            .having((r) => r.reason, 'reason', EsimErrorCode.euiccDisabled),
      );
      expect(result.status.isHardwareSupported, isTrue);
      expect(result.status.warnings, contains(EsimCompatibilityWarning.euiccDisabled));
    });

    test('isEnabled() failure is unknown with the error message', () {
      final result = EsimCompatibilityEvaluator.evaluateAndroid(
        android(enabled: null, enabledError: 'DeadObjectException: binder died'),
      );
      expect(
        result,
        isA<EsimSupportUnknown>()
            .having((r) => r.message, 'message', contains('binder died')),
      );
    });

    test('emulator and missing activation intent produce warnings', () {
      final result = EsimCompatibilityEvaluator.evaluateAndroid(
        android(emulator: true, canStartActivation: false),
      );
      expect(result.status.isSimulator, isTrue);
      expect(
        result.status.warnings,
        containsAll([
          EsimCompatibilityWarning.simulator,
          EsimCompatibilityWarning.systemActivationUnavailable,
        ]),
      );
    });
  });

  group('iOS Mode A (registry)', () {
    test('known eSIM iPhone is supported with probable confidence', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(ios());
      expect(result, isA<EsimSupported>());
      expect(result.status.confidence, EsimSupportConfidence.probable);
      expect(result.status.ios!.device.name, 'iPhone 16');
      expect(result.status.ios!.coreTelephonyQueried, isFalse);
    });

    test('cellular iPad is supported (esim_compatibility said false)', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(ios(machine: 'iPad13,6'));
      expect(result, isA<EsimSupported>());
    });

    test('Wi-Fi iPad is unsupported (esim_manager said true)', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(ios(machine: 'iPad13,4'));
      expect(
        result,
        isA<EsimUnsupported>()
            .having((r) => r.reason, 'reason', EsimErrorCode.unsupportedDevice),
      );
    });

    test('future iPhone is supported with low confidence and a warning', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(ios(machine: 'iPhone20,1'));
      expect(result, isA<EsimSupported>());
      expect(result.status.confidence, EsimSupportConfidence.low);
      expect(
        result.status.warnings,
        contains(EsimCompatibilityWarning.unrecognizedDeviceModel),
      );
    });

    test('unknown modern iPad is unknown and points to overrides', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(ios(machine: 'iPad19,2'));
      expect(
        result,
        isA<EsimSupportUnknown>()
            .having((r) => r.message, 'message', contains('includeModels')),
      );
    });

    test('app overrides are honoured and flagged', () {
      final included = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'iPad19,2'),
        options: const IosCompatibilityOptions(includeModels: {'iPad19,2'}),
      );
      expect(included, isA<EsimSupported>());
      expect(included.status.warnings, contains(EsimCompatibilityWarning.appOverride));

      final excluded = EsimCompatibilityEvaluator.evaluateIos(
        ios(),
        options: const IosCompatibilityOptions(
          includeModels: {'iPhone17,3'},
          excludeModels: {'iPhone17,3'},
        ),
      );
      expect(excluded, isA<EsimUnsupported>());
    });

    test('registry passed to the evaluator is extended, not replaced', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'iPad19,2'),
        registry: const IosEsimDeviceRegistry(additionalCapable: {'iPad19,2'}),
      );
      expect(result, isA<EsimSupported>());
    });

    test('mainland China / HK / Macau region lowers confidence', () {
      for (final region in ['CN', 'hk', 'MO']) {
        final result = EsimCompatibilityEvaluator.evaluateIos(ios(region: region));
        expect(result, isA<EsimSupported>(), reason: region);
        expect(result.status.confidence, EsimSupportConfidence.low, reason: region);
        expect(
          result.status.warnings,
          contains(EsimCompatibilityWarning.regionalDualPhysicalSimRisk),
          reason: region,
        );
      }
    });

    test('eSIM-only models skip the regional warning', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'iPhone18,4', region: 'CN'),
      );
      expect(
        result.status.warnings,
        isNot(contains(EsimCompatibilityWarning.regionalDualPhysicalSimRisk)),
      );
      expect(result.status.confidence, EsimSupportConfidence.probable);
    });

    test('simulator is unsupported but reports the simulated model', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'arm64', simulator: true, simulatedModel: 'iPhone17,1'),
      );
      expect(result, isA<EsimUnsupported>());
      expect(result.status.isSimulator, isTrue);
      expect(result.status.isHardwareSupported, isTrue);
      expect(result.status.ios!.effectiveModelIdentifier, 'iPhone17,1');
      expect(result.status.warnings, contains(EsimCompatibilityWarning.simulator));
    });

    test('iOS app on a Mac is unsupported', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'MacBookPro18,3', mac: true),
      );
      expect(result, isA<EsimUnsupported>());
      expect(result.status.warnings, contains(EsimCompatibilityWarning.iosAppOnMac));
    });

    test('iOS < 17.4 warns that the Universal Link is unavailable', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(systemVersion: '17.3.1', linkSupported: false),
      );
      expect(result, isA<EsimSupported>());
      expect(
        result.status.warnings,
        contains(EsimCompatibilityWarning.universalLinkUnavailable),
      );
    });
  });

  group('iOS Mode B (CoreTelephony)', () {
    test('supportsCellularPlan true confirms, even for unknown models', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'iPad19,2', region: 'CN', ctQueried: true, supportsCellularPlan: true),
        options: const IosCompatibilityOptions(mode: IosCheckMode.combined),
      );
      expect(result, isA<EsimSupported>());
      expect(result.status.confidence, EsimSupportConfidence.confirmed);
      expect(
        result.status.warnings,
        isNot(contains(EsimCompatibilityWarning.regionalDualPhysicalSimRisk)),
      );
    });

    test('combined: false never downgrades the registry verdict', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(ctQueried: true, supportsCellularPlan: false),
        options: const IosCompatibilityOptions(mode: IosCheckMode.combined),
      );
      expect(result, isA<EsimSupported>());
      expect(
        result.status.warnings,
        contains(EsimCompatibilityWarning.coreTelephonyMayRequireEntitlement),
      );
    });

    test('coreTelephony mode: false means unsupported (entitled apps)', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(ctQueried: true, supportsCellularPlan: false),
        options: const IosCompatibilityOptions(mode: IosCheckMode.coreTelephony),
      );
      expect(result, isA<EsimUnsupported>());
      expect(result.status.ios!.supportsCellularPlan, isFalse);
    });

    test('Mode B result is ignored when the registry mode is selected', () {
      final result = EsimCompatibilityEvaluator.evaluateIos(
        ios(machine: 'iPad19,2', ctQueried: true, supportsCellularPlan: true),
      );
      expect(result, isA<EsimSupportUnknown>());
    });
  });
}
