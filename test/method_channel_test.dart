import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unified_esim/unified_esim.dart';

/// Exercises the real MethodChannel wire format against a mocked native side.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(MethodChannelUnifiedEsim.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC');
  late List<MethodCall> calls;

  void mockNative(Object? Function(MethodCall call) handler) {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('default instance is the method-channel implementation', () {
    expect(UnifiedEsimPlatform.instance, isA<MethodChannelUnifiedEsim>());
  });

  test('install strategies map to native method names', () async {
    mockNative((call) => {'status': 'unavailable', 'errorCode': 'noHandler'});
    final result = await UnifiedEsim(targetPlatform: TargetPlatform.android).install(
      code,
      options: const EsimInstallOptions(strategies: EsimInstallStrategy.values),
    );
    expect(calls.map((c) => c.method), [
      'installViaUniversalLink',
      'installViaSystemLpa',
      'installViaDirectApi',
    ]);
    expect((result as EsimInstallFailed).code, EsimErrorCode.noStrategyAvailable);
  });

  test('native outcome maps decode every status', () async {
    const statuses = {
      'installed': EsimInstallStatus.installed,
      'launched': EsimInstallStatus.launchedExternalFlow,
      'verifyInSettings': EsimInstallStatus.userFlowCompletedVerifyInSettings,
      'cancelled': EsimInstallStatus.cancelled,
      'failed': EsimInstallStatus.failed,
    };
    for (final entry in statuses.entries) {
      mockNative((call) => {
            'status': entry.key,
            'errorCode': entry.key == 'failed' ? 'smdpOrNetworkError' : null,
            'platformCode': 7,
          });
      final result = await UnifiedEsim(targetPlatform: TargetPlatform.android)
          .install(code, options: const EsimInstallOptions(strategies: [EsimInstallStrategy.universalLink]));
      expect(result.status, entry.value, reason: entry.key);
      if (result case EsimInstallFailed(:final code, :final platformCode)) {
        expect(code, EsimErrorCode.smdpOrNetworkError);
        expect(platformCode, 7);
      }
    }
  });

  test('malformed native replies are failures, not crashes', () async {
    mockNative((call) => {'status': 'somethingNew'});
    final result = await UnifiedEsim(targetPlatform: TargetPlatform.android)
        .install(code, options: const EsimInstallOptions(strategies: [EsimInstallStrategy.universalLink]));
    expect((result as EsimInstallFailed).code, EsimErrorCode.unknown);

    mockNative((call) => null);
    final empty = await UnifiedEsim(targetPlatform: TargetPlatform.android)
        .install(code, options: const EsimInstallOptions(strategies: [EsimInstallStrategy.universalLink]));
    expect(empty, isA<EsimInstallFailed>());
  });

  test('compatibility diagnostics round-trip for Android', () async {
    mockNative((call) => {
          'platform': 'android',
          'sdkInt': 35,
          'hasEuiccFeature': false,
          'euiccManagerAvailable': false,
          'isEuiccEnabled': null,
        });
    final result =
        await UnifiedEsim(targetPlatform: TargetPlatform.android).checkCompatibility();
    expect(calls.single.method, 'getCompatibilityDiagnostics');
    expect(calls.single.arguments, {'queryCoreTelephony': false});
    expect(
      result,
      isA<EsimUnsupported>()
          .having((r) => r.reason, 'reason', EsimErrorCode.unsupportedDevice),
    );
  });

  test('a native PlatformException makes compatibility unknown', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom', message: 'binder died');
    });
    final result =
        await UnifiedEsim(targetPlatform: TargetPlatform.iOS).checkCompatibility();
    expect(
      result,
      isA<EsimSupportUnknown>()
          .having((r) => r.message, 'message', contains('binder died')),
    );
  });

  test('metadata PlatformException becomes a typed EsimException', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'carrierPrivilegeMissing', message: 'no');
    });
    expect(
      UnifiedEsim(targetPlatform: TargetPlatform.android).getDeviceMetadata(),
      throwsA(
        isA<EsimException>().having(
          (e) => e.code,
          'code',
          EsimErrorCode.carrierPrivilegeMissing,
        ),
      ),
    );
  });

  test('native onInstallProgress callbacks reach the progress stream', () async {
    final platform = MethodChannelUnifiedEsim();
    final events = <NativeInstallProgress>[];
    final sub = platform.nativeProgress.listen(events.add);

    await messenger.handlePlatformMessage(
      MethodChannelUnifiedEsim.channelName,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onInstallProgress', {
          'strategy': 'directApi',
          'stage': 'resolutionStarted',
        }),
      ),
      (_) {},
    );
    await pumpEventQueue();
    await sub.cancel();

    expect(events.single.stage, 'resolutionStarted');
    expect(events.single.strategy, EsimInstallStrategy.directApi);
  });
}
