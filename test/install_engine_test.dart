import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:unified_esim/unified_esim.dart';

/// A scripted platform: each strategy returns a queued outcome, or throws.
class FakePlatform extends UnifiedEsimPlatform with MockPlatformInterfaceMixin {
  final Map<EsimInstallStrategy, FutureOr<NativeInstallOutcome> Function()>
      handlers = {};
  final List<(EsimInstallStrategy, Map<String, Object?>)> calls = [];
  final StreamController<NativeInstallProgress> progress =
      StreamController<NativeInstallProgress>.broadcast();
  Map<Object?, Object?> diagnostics = const {};
  Map<Object?, Object?> metadata = const {};
  bool lastQueryCoreTelephony = false;
  String settingsTarget = 'embeddedSubscriptions';

  void respond(EsimInstallStrategy strategy, NativeInstallOutcome outcome) =>
      handlers[strategy] = () => outcome;

  @override
  Future<NativeInstallOutcome> install(
    EsimInstallStrategy strategy,
    Map<String, Object?> arguments,
  ) async {
    calls.add((strategy, arguments));
    final handler = handlers[strategy];
    if (handler == null) {
      throw MissingPluginException('no handler for $strategy');
    }
    return handler();
  }

  @override
  Future<Map<Object?, Object?>> getCompatibilityDiagnostics({
    required bool queryCoreTelephony,
  }) async {
    lastQueryCoreTelephony = queryCoreTelephony;
    return diagnostics;
  }

  @override
  Future<Map<Object?, Object?>> getDeviceMetadata({
    required bool includeEid,
  }) async =>
      metadata;

  @override
  Future<String> openEsimSettings() async => settingsTarget;

  @override
  Stream<NativeInstallProgress> get nativeProgress => progress.stream;
}

const unavailable = NativeInstallOutcome(
  status: NativeInstallStatus.unavailable,
  errorCode: EsimErrorCode.noHandler,
  message: 'no handler',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC-123');
  late FakePlatform platform;

  UnifiedEsim esim(TargetPlatform target) =>
      UnifiedEsim(platform: platform, targetPlatform: target);

  setUp(() => platform = FakePlatform());

  group('strategy selection & fallback', () {
    test('universal link success returns Launched with the Android URL', () async {
      platform.respond(
        EsimInstallStrategy.universalLink,
        const NativeInstallOutcome(
          status: NativeInstallStatus.launched,
          handlerVerified: true,
        ),
      );
      final result = await esim(TargetPlatform.android).install(code);

      expect(result, isA<EsimInstallLaunched>());
      final launched = result as EsimInstallLaunched;
      expect(launched.status, EsimInstallStatus.launchedExternalFlow);
      expect(launched.handlerVerified, isTrue);
      expect(launched.url!.host, 'esimsetup.android.com');
      expect(platform.calls.single.$2['url'], launched.url.toString());
      expect(platform.calls.single.$2['requireNonBrowser'], isTrue);
      expect(result.attempts.single.outcome, EsimAttemptOutcome.completed);
    });

    test('iOS uses the Apple link', () async {
      platform.respond(
        EsimInstallStrategy.universalLink,
        const NativeInstallOutcome(status: NativeInstallStatus.launched),
      );
      final result = await esim(TargetPlatform.iOS).install(code);
      expect((result as EsimInstallLaunched).url!.host, 'esimsetup.apple.com');
    });

    test('unavailable link falls back to the system LPA', () async {
      platform
        ..respond(EsimInstallStrategy.universalLink, unavailable)
        ..respond(
          EsimInstallStrategy.systemLpa,
          const NativeInstallOutcome(status: NativeInstallStatus.installed),
        );
      final result = await esim(TargetPlatform.android).install(code);

      expect(result, isA<EsimInstallSucceeded>());
      expect(result.strategy, EsimInstallStrategy.systemLpa);
      expect(result.attempts.map((a) => a.outcome), [
        EsimAttemptOutcome.unavailable,
        EsimAttemptOutcome.completed,
      ]);
      expect(platform.calls.last.$2, {
        'useQrScanner': true,
        'fallbackToSettings': true,
        'timeoutMs': const Duration(minutes: 10).inMilliseconds,
      });
    });

    test('system LPA RESULT_CANCELED + change → NeedsVerification', () async {
      platform.respond(
        EsimInstallStrategy.systemLpa,
        const NativeInstallOutcome(
          status: NativeInstallStatus.verifyInSettings,
          platformCode: 0,
          subscriptionChangeObserved: true,
        ),
      );
      final result = await esim(TargetPlatform.android).install(
        code,
        options: const EsimInstallOptions(
          strategies: [EsimInstallStrategy.systemLpa],
        ),
      );
      expect(result, isA<EsimInstallNeedsVerification>());
      final needs = result as EsimInstallNeedsVerification;
      expect(needs.status, EsimInstallStatus.userFlowCompletedVerifyInSettings);
      expect(needs.subscriptionChangeObserved, isTrue);
      expect(needs.platformResultCode, 0);
    });

    test('user cancellation is terminal: no fallback', () async {
      platform
        ..respond(
          EsimInstallStrategy.universalLink,
          const NativeInstallOutcome(status: NativeInstallStatus.cancelled),
        )
        ..respond(
          EsimInstallStrategy.systemLpa,
          const NativeInstallOutcome(status: NativeInstallStatus.installed),
        );
      final result = await esim(TargetPlatform.android).install(code);
      expect(result, isA<EsimInstallCancelled>());
      expect(platform.calls, hasLength(1));
    });

    test('hard failures are terminal and keep platform codes', () async {
      platform.respond(
        EsimInstallStrategy.directApi,
        const NativeInstallOutcome(
          status: NativeInstallStatus.failed,
          errorCode: EsimErrorCode.invalidActivationCode,
          message: 'eUICC error 10001.',
          platformCode: 10001,
          detailedCode: 42,
        ),
      );
      final result = await esim(TargetPlatform.android).install(
        code,
        options: const EsimInstallOptions(
          strategies: [
            EsimInstallStrategy.directApi,
            EsimInstallStrategy.universalLink,
          ],
        ),
      );
      expect(
        result,
        isA<EsimInstallFailed>()
            .having((r) => r.code, 'code', EsimErrorCode.invalidActivationCode)
            .having((r) => r.platformCode, 'platformCode', 10001)
            .having((r) => r.detailedCode, 'detailedCode', 42),
      );
      expect(platform.calls, hasLength(1));
    });

    test('carrier-privilege failure falls back to the universal link', () async {
      platform
        ..respond(
          EsimInstallStrategy.directApi,
          const NativeInstallOutcome(
            status: NativeInstallStatus.failed,
            errorCode: EsimErrorCode.carrierPrivilegeMissing,
          ),
        )
        ..respond(
          EsimInstallStrategy.universalLink,
          const NativeInstallOutcome(status: NativeInstallStatus.launched),
        );
      final result = await esim(TargetPlatform.android).install(
        code,
        options: const EsimInstallOptions(
          strategies: [
            EsimInstallStrategy.directApi,
            EsimInstallStrategy.universalLink,
          ],
        ),
      );
      expect(result, isA<EsimInstallLaunched>());
      expect(result.attempts.first.outcome, EsimAttemptOutcome.failedFallingBack);
      expect(result.attempts.first.errorCode, EsimErrorCode.carrierPrivilegeMissing);
    });

    test('fallbackOn is configurable', () async {
      platform
        ..respond(
          EsimInstallStrategy.directApi,
          const NativeInstallOutcome(
            status: NativeInstallStatus.failed,
            errorCode: EsimErrorCode.carrierPrivilegeMissing,
          ),
        )
        ..respond(
          EsimInstallStrategy.universalLink,
          const NativeInstallOutcome(status: NativeInstallStatus.launched),
        );
      final result = await esim(TargetPlatform.android).install(
        code,
        options: const EsimInstallOptions(
          strategies: [
            EsimInstallStrategy.directApi,
            EsimInstallStrategy.universalLink,
          ],
          fallbackOn: {},
        ),
      );
      expect(result, isA<EsimInstallFailed>());
    });

    test('all strategies unavailable → noStrategyAvailable with reasons', () async {
      platform
        ..respond(EsimInstallStrategy.universalLink, unavailable)
        ..respond(EsimInstallStrategy.systemLpa, unavailable);
      final result = await esim(TargetPlatform.android).install(code);
      expect(
        result,
        isA<EsimInstallFailed>()
            .having((r) => r.code, 'code', EsimErrorCode.noStrategyAvailable)
            .having((r) => r.message, 'message', contains('universalLink=noHandler')),
      );
      expect(result.attempts, hasLength(2));
    });

    test('fallback that later fails reports the last real error', () async {
      platform
        ..respond(
          EsimInstallStrategy.directApi,
          const NativeInstallOutcome(
            status: NativeInstallStatus.failed,
            errorCode: EsimErrorCode.entitlementMissing,
          ),
        )
        ..respond(EsimInstallStrategy.universalLink, unavailable);
      final result = await esim(TargetPlatform.iOS).install(
        code,
        options: const EsimInstallOptions(
          strategies: [
            EsimInstallStrategy.directApi,
            EsimInstallStrategy.universalLink,
          ],
        ),
      );
      expect((result as EsimInstallFailed).code, EsimErrorCode.noHandler);
    });

    test('system LPA is skipped on iOS without a native call', () async {
      platform.respond(
        EsimInstallStrategy.universalLink,
        const NativeInstallOutcome(
          status: NativeInstallStatus.unavailable,
          errorCode: EsimErrorCode.unsupportedOsVersion,
        ),
      );
      final result = await esim(TargetPlatform.iOS).install(code);
      expect(result, isA<EsimInstallFailed>());
      expect(platform.calls.map((c) => c.$1), [EsimInstallStrategy.universalLink]);
      expect(result.attempts.last.errorCode, EsimErrorCode.strategyNotSupported);
    });

    test('duplicate strategies run once', () async {
      platform.respond(EsimInstallStrategy.universalLink, unavailable);
      await esim(TargetPlatform.android).install(
        code,
        options: const EsimInstallOptions(
          strategies: [
            EsimInstallStrategy.universalLink,
            EsimInstallStrategy.universalLink,
          ],
        ),
      );
      expect(platform.calls, hasLength(1));
    });

    test('unsupported host platform fails without native calls', () async {
      final result = await esim(TargetPlatform.linux).install(code);
      expect((result as EsimInstallFailed).code, EsimErrorCode.strategyNotSupported);
      expect(platform.calls, isEmpty);
    });
  });

  group('direct API', () {
    test('sends separate fields and the prefix-free Android code', () async {
      platform.respond(
        EsimInstallStrategy.directApi,
        const NativeInstallOutcome(status: NativeInstallStatus.installed),
      );
      final withOid = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC$1.2.3');
      final result = await esim(TargetPlatform.android).install(
        withOid,
        options: const EsimInstallOptions(
          strategies: [EsimInstallStrategy.directApi],
          switchAfterDownload: false,
          timeout: Duration(minutes: 2),
        ),
      );
      expect(result.isInstalled, isTrue);
      expect(platform.calls.single.$2, {
        'activationCode': r'1$smdp.example.com$ABC$1.2.3',
        'smdpAddress': 'smdp.example.com',
        'matchingId': 'ABC',
        'oid': '1.2.3',
        'confirmationCode': null,
        'switchAfterDownload': false,
        'timeoutMs': 120000,
      });
    });

    test('a required confirmation code that is missing skips the strategy', () async {
      final needsCode = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC$$1');
      platform.respond(
        EsimInstallStrategy.universalLink,
        const NativeInstallOutcome(status: NativeInstallStatus.launched),
      );
      final result = await esim(TargetPlatform.android).install(
        needsCode,
        options: const EsimInstallOptions(
          strategies: [
            EsimInstallStrategy.directApi,
            EsimInstallStrategy.universalLink,
          ],
        ),
      );
      expect(result, isA<EsimInstallLaunched>());
      expect(result.attempts.first.errorCode, EsimErrorCode.invalidConfirmationCode);
      expect(platform.calls.map((c) => c.$1), [EsimInstallStrategy.universalLink]);
    });

    test('a supplied confirmation code is forwarded', () async {
      final needsCode = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC$$1');
      platform.respond(
        EsimInstallStrategy.directApi,
        const NativeInstallOutcome(status: NativeInstallStatus.installed),
      );
      await esim(TargetPlatform.android).install(
        needsCode,
        options: const EsimInstallOptions(
          strategies: [EsimInstallStrategy.directApi],
          confirmationCode: '1234',
        ),
      );
      expect(platform.calls.single.$2['confirmationCode'], '1234');
    });
  });

  group('platform errors', () {
    test('MissingPluginException → strategy unavailable → fallback', () async {
      // No handler registered for universalLink: FakePlatform throws.
      platform.respond(
        EsimInstallStrategy.systemLpa,
        const NativeInstallOutcome(status: NativeInstallStatus.installed),
      );
      final result = await esim(TargetPlatform.android).install(code);
      expect(result, isA<EsimInstallSucceeded>());
      expect(result.attempts.first.errorCode, EsimErrorCode.strategyNotSupported);
    });

    test('PlatformException with a known code is typed', () async {
      platform.handlers[EsimInstallStrategy.universalLink] =
          () => throw PlatformException(code: 'operationBusy', message: 'busy');
      final result = await esim(TargetPlatform.android).install(code);
      expect(
        result,
        isA<EsimInstallFailed>()
            .having((r) => r.code, 'code', EsimErrorCode.operationBusy)
            .having((r) => r.message, 'message', 'busy'),
      );
    });

    test('PlatformException with an unknown code → platformError', () async {
      platform.handlers[EsimInstallStrategy.universalLink] =
          () => throw PlatformException(code: 'weird');
      final result = await esim(TargetPlatform.android).install(code);
      expect((result as EsimInstallFailed).code, EsimErrorCode.platformError);
    });

    test('a native call that never answers times out', () {
      fakeAsync((async) {
        platform.handlers[EsimInstallStrategy.systemLpa] =
            () => Completer<NativeInstallOutcome>().future;
        EsimInstallResult? result;
        esim(TargetPlatform.android)
            .install(
              code,
              options: const EsimInstallOptions(
                strategies: [EsimInstallStrategy.systemLpa],
                timeout: Duration(minutes: 1),
              ),
            )
            .then((r) => result = r);
        async.elapse(const Duration(seconds: 89));
        expect(result, isNull);
        async.elapse(const Duration(seconds: 2));
        expect(
          result,
          isA<EsimInstallFailed>()
              .having((r) => r.code, 'code', EsimErrorCode.timeout),
        );
      });
    });
  });

  group('concurrency, clipboard and progress', () {
    test('a second install while one runs is rejected', () async {
      final pending = Completer<NativeInstallOutcome>();
      platform.handlers[EsimInstallStrategy.universalLink] = () => pending.future;
      final api = esim(TargetPlatform.android);

      final first = api.install(code);
      final second = await api.install(code);
      expect((second as EsimInstallFailed).code, EsimErrorCode.alreadyInProgress);

      pending.complete(const NativeInstallOutcome(status: NativeInstallStatus.launched));
      expect(await first, isA<EsimInstallLaunched>());
      // The guard is released afterwards.
      platform.respond(
        EsimInstallStrategy.universalLink,
        const NativeInstallOutcome(status: NativeInstallStatus.launched),
      );
      expect(await api.install(code), isA<EsimInstallLaunched>());
    });

    test('copyActivationCodeForManualEntry writes the clipboard', () async {
      final clipboard = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipboard.add(call.arguments);
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      platform.respond(
        EsimInstallStrategy.systemLpa,
        const NativeInstallOutcome(status: NativeInstallStatus.cancelled),
      );
      await esim(TargetPlatform.android).install(
        code,
        options: const EsimInstallOptions(
          strategies: [EsimInstallStrategy.systemLpa],
          copyActivationCodeForManualEntry: true,
        ),
      );
      expect(clipboard, [
        {'text': r'LPA:1$smdp.example.com$ABC-123'},
      ]);
    });

    test('progress stream reports attempts, native stages and completion', () async {
      platform
        ..respond(EsimInstallStrategy.universalLink, unavailable)
        ..handlers[EsimInstallStrategy.systemLpa] = () {
          platform.progress.add(const NativeInstallProgress(
            stage: 'awaitingUserFlow',
            strategy: EsimInstallStrategy.systemLpa,
          ));
          return const NativeInstallOutcome(status: NativeInstallStatus.installed);
        };
      final api = esim(TargetPlatform.android);
      final events = <EsimInstallProgress>[];
      final sub = api.installProgress.listen(events.add);

      await api.install(code);
      await pumpEventQueue();
      await sub.cancel();

      expect(events.map((e) => e.stage), [
        EsimInstallStage.attemptStarted,
        EsimInstallStage.attemptFinished,
        EsimInstallStage.attemptStarted,
        EsimInstallStage.native,
        EsimInstallStage.attemptFinished,
        EsimInstallStage.completed,
      ]);
      expect(events[3].nativeStage, 'awaitingUserFlow');
      expect(events.last.result, isA<EsimInstallSucceeded>());
    });
  });

  group('compatibility, metadata and settings through the facade', () {
    test('Mode B flag reaches native only on iOS', () async {
      platform.diagnostics = {
        'machine': 'iPhone17,3',
        'systemVersion': '18.0',
        'universalLinkSupported': true,
      };
      await esim(TargetPlatform.iOS).checkCompatibility(
        ios: const IosCompatibilityOptions(mode: IosCheckMode.combined),
      );
      expect(platform.lastQueryCoreTelephony, isTrue);

      platform.diagnostics = {
        'sdkInt': 36,
        'hasEuiccFeature': true,
        'euiccManagerAvailable': true,
        'isEuiccEnabled': true,
      };
      final android = await esim(TargetPlatform.android).checkCompatibility(
        ios: const IosCompatibilityOptions(mode: IosCheckMode.combined),
      );
      expect(platform.lastQueryCoreTelephony, isFalse);
      expect(android, isA<EsimSupported>());
    });

    test('non-mobile platforms are unsupported without native calls', () async {
      final result = await esim(TargetPlatform.windows).checkCompatibility();
      expect(result.status.platform, EsimPlatform.other);
      expect(result, isA<EsimUnsupported>());
    });

    test('metadata decodes EID errors and subscriptions', () async {
      platform.metadata = {
        'eid': null,
        'eidError': 'carrierPrivilegeMissing',
        'euiccOsVersion': '2.2.0',
        'hasCarrierPrivileges': false,
        'activeModemCount': 2,
        'simOperatorName': '',
        'networkOperatorName': 'Example Mobile',
        'accessibleSubscriptions': [
          {
            'subscriptionId': 3,
            'carrierName': 'MVNO',
            'isEmbedded': true,
          },
        ],
      };
      final meta = await esim(TargetPlatform.android).getDeviceMetadata();
      expect(meta.eid, isNull);
      expect(meta.eidUnavailableReason, EsimErrorCode.carrierPrivilegeMissing);
      expect(meta.activeModemCount, 2);
      expect(meta.simOperatorName, isNull); // empty strings are dropped
      expect(meta.networkOperatorName, 'Example Mobile');
      expect(meta.accessibleSubscriptions.single.isEmbedded, isTrue);
    });

    test('openEsimSettings decodes the target', () async {
      expect(
        await esim(TargetPlatform.android).openEsimSettings(),
        EsimSettingsTarget.embeddedSubscriptions,
      );
      platform.settingsTarget = 'bogus';
      expect(
        await esim(TargetPlatform.android).openEsimSettings(),
        EsimSettingsTarget.none,
      );
    });
  });
}
