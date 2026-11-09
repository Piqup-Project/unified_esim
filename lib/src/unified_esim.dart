import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable, kIsWeb;
import 'package:flutter/services.dart';

import 'compatibility/compatibility_evaluator.dart';
import 'install/install_options.dart';
import 'ios/ios_device_registry.dart';
import 'lpa/lpa_activation_code.dart';
import 'models/esim_compatibility.dart';
import 'models/esim_device_metadata.dart';
import 'models/esim_error_code.dart';
import 'models/esim_install_result.dart';
import 'platform/unified_esim_platform_interface.dart';

/// Thrown by [UnifiedEsim.getDeviceMetadata] and [UnifiedEsim.openEsimSettings]
/// when the platform call fails.
@immutable
class EsimException implements Exception {
  /// Creates an exception.
  const EsimException(this.code, this.message);

  /// The typed reason.
  final EsimErrorCode code;

  /// A human-readable explanation.
  final String message;

  @override
  String toString() => 'EsimException(${code.name}): $message';
}

/// The entry point: compatibility diagnostics, device metadata, settings
/// shortcuts and multi-strategy eSIM installation.
class UnifiedEsim {
  /// Creates an instance.
  ///
  /// [platform], [iosRegistry] and [targetPlatform] are injectable for tests
  /// and for apps that extend the iOS device registry.
  UnifiedEsim({
    UnifiedEsimPlatform? platform,
    this.iosRegistry = const IosEsimDeviceRegistry(),
    TargetPlatform? targetPlatform,
  })  : _platformOverride = platform,
        _targetPlatformOverride = targetPlatform;

  final UnifiedEsimPlatform? _platformOverride;
  final TargetPlatform? _targetPlatformOverride;

  /// The iOS device registry used by [checkCompatibility].
  final IosEsimDeviceRegistry iosRegistry;

  UnifiedEsimPlatform get _platform =>
      _platformOverride ?? UnifiedEsimPlatform.instance;

  bool _installing = false;
  StreamSubscription<NativeInstallProgress>? _nativeProgressSubscription;
  final StreamController<EsimInstallProgress> _progress =
      StreamController<EsimInstallProgress>.broadcast();

  /// Installation progress: attempts, fallbacks, native stages, completion.
  Stream<EsimInstallProgress> get installProgress {
    _nativeProgressSubscription ??= _platform.nativeProgress.listen(
      (event) => _progress.add(
        EsimInstallProgress(
          stage: EsimInstallStage.native,
          strategy: event.strategy,
          nativeStage: event.stage,
        ),
      ),
    );
    return _progress.stream;
  }

  /// Stops forwarding native progress and closes [installProgress].
  Future<void> dispose() async {
    await _nativeProgressSubscription?.cancel();
    await _progress.close();
  }

  TargetPlatform? get _target {
    if (_targetPlatformOverride != null) return _targetPlatformOverride;
    if (kIsWeb) return null;
    return defaultTargetPlatform;
  }

  bool get _isAndroid => _target == TargetPlatform.android;
  bool get _isIos => _target == TargetPlatform.iOS;

  // ---------------------------------------------------------------------------
  // Compatibility
  // ---------------------------------------------------------------------------

  /// Checks whether this device can use eSIM, with full diagnostics.
  ///
  /// - Android: API ≥ 28, `FEATURE_TELEPHONY_EUICC`, a non-null
  ///   `EuiccManager` and `isEnabled()`.
  /// - iOS: [IosCompatibilityOptions.mode] chooses the registry (Mode A),
  ///   CoreTelephony (Mode B, entitled apps only) or both.
  ///
  /// Never throws: platform errors produce [EsimSupportUnknown].
  Future<EsimCompatibilityResult> checkCompatibility({
    IosCompatibilityOptions ios = const IosCompatibilityOptions(),
  }) async {
    if (!_isAndroid && !_isIos) {
      return EsimUnsupported(
        const EsimCompatibilityStatus(
          platform: EsimPlatform.other,
          osVersion: 'n/a',
          isOsSupported: false,
          isHardwareSupported: false,
          confidence: EsimSupportConfidence.confirmed,
        ),
        reason: EsimErrorCode.unsupportedDevice,
      );
    }
    final Map<Object?, Object?> raw;
    try {
      raw = await _platform.getCompatibilityDiagnostics(
        queryCoreTelephony: _isIos && ios.queriesCoreTelephony,
      );
    } on PlatformException catch (e) {
      return _unknownCompatibility('${e.code}: ${e.message}');
    } on MissingPluginException catch (e) {
      return _unknownCompatibility('Plugin not registered: ${e.message}');
    }
    return _isAndroid
        ? EsimCompatibilityEvaluator.evaluateAndroid(raw)
        : EsimCompatibilityEvaluator.evaluateIos(
            raw,
            options: ios,
            registry: iosRegistry,
          );
  }

  EsimSupportUnknown _unknownCompatibility(String message) => EsimSupportUnknown(
        EsimCompatibilityStatus(
          platform: _isAndroid ? EsimPlatform.android : EsimPlatform.ios,
          osVersion: 'unknown',
          isOsSupported: false,
          confidence: EsimSupportConfidence.low,
        ),
        message: message,
      );

  // ---------------------------------------------------------------------------
  // Metadata & settings
  // ---------------------------------------------------------------------------

  /// Reads eUICC and carrier metadata that needs no private APIs.
  ///
  /// The EID is only returned on Android when the app has carrier privileges;
  /// otherwise [EsimDeviceMetadata.eidUnavailableReason] says why.
  ///
  /// Throws [EsimException] if the platform call fails.
  Future<EsimDeviceMetadata> getDeviceMetadata({bool includeEid = true}) async {
    final platform = _isAndroid
        ? EsimPlatform.android
        : (_isIos ? EsimPlatform.ios : EsimPlatform.other);
    if (platform == EsimPlatform.other) {
      return const EsimDeviceMetadata(platform: EsimPlatform.other);
    }
    try {
      final raw = await _platform.getDeviceMetadata(includeEid: includeEid);
      return EsimDeviceMetadata.fromMap(platform, raw);
    } on PlatformException catch (e) {
      throw EsimException(
        EsimErrorCode.fromWire(e.code) == EsimErrorCode.unknown
            ? EsimErrorCode.platformError
            : EsimErrorCode.fromWire(e.code),
        e.message ?? e.code,
      );
    } on MissingPluginException catch (e) {
      throw EsimException(
        EsimErrorCode.strategyNotSupported,
        e.message ?? 'Plugin not registered.',
      );
    }
  }

  /// Opens the most specific eSIM / cellular settings screen available.
  ///
  /// Android tries the eSIM list, network-operator settings, wireless settings
  /// and system settings, in that order. iOS can only open the app's own page
  /// in Settings: there is no public deep link to Cellular settings, and
  /// private `App-prefs:` URLs are rejected in App Review.
  Future<EsimSettingsTarget> openEsimSettings() async {
    try {
      final wire = await _platform.openEsimSettings();
      return EsimSettingsTarget.values.firstWhere(
        (t) => t.name == wire,
        orElse: () => EsimSettingsTarget.none,
      );
    } on PlatformException catch (e) {
      throw EsimException(EsimErrorCode.launchFailed, e.message ?? e.code);
    } on MissingPluginException {
      return EsimSettingsTarget.none;
    }
  }

  // ---------------------------------------------------------------------------
  // Installation
  // ---------------------------------------------------------------------------

  /// Installs [code] by trying [EsimInstallOptions.strategies] in order.
  ///
  /// A strategy that cannot run on this device (unsupported OS version, no
  /// handler, missing carrier privilege or entitlement…) falls back to the
  /// next one. User cancellation, invalid codes and network errors are
  /// returned immediately. Every attempt is recorded in
  /// [EsimInstallResult.attempts].
  ///
  /// Never throws.
  Future<EsimInstallResult> install(
    LpaActivationCode code, {
    EsimInstallOptions options = const EsimInstallOptions(),
  }) async {
    if (_installing) {
      return const EsimInstallFailed(
        strategy: null,
        attempts: [],
        code: EsimErrorCode.alreadyInProgress,
        message: 'Another eSIM installation is still running.',
      );
    }
    _installing = true;
    try {
      final result = await _runStrategies(code, options);
      _emit(EsimInstallProgress(
        stage: EsimInstallStage.completed,
        strategy: result.strategy,
        result: result,
      ));
      return result;
    } finally {
      _installing = false;
    }
  }

  void _emit(EsimInstallProgress event) {
    if (!_progress.isClosed) _progress.add(event);
  }

  Future<EsimInstallResult> _runStrategies(
    LpaActivationCode code,
    EsimInstallOptions options,
  ) async {
    final attempts = <EsimInstallAttempt>[];
    if (!_isAndroid && !_isIos) {
      return EsimInstallFailed(
        strategy: null,
        attempts: attempts,
        code: EsimErrorCode.strategyNotSupported,
        message: 'eSIM installation is only available on Android and iOS.',
      );
    }

    EsimInstallStrategy? lastStrategy;
    NativeInstallOutcome? lastFailure;
    for (final strategy in LinkedHashSet.of(options.strategies)) {
      lastStrategy = strategy;
      _emit(EsimInstallProgress(
        stage: EsimInstallStage.attemptStarted,
        strategy: strategy,
      ));
      final outcome = await _attempt(strategy, code, options);
      final unmodifiable = List<EsimInstallAttempt>.unmodifiable;

      EsimInstallAttempt record(EsimAttemptOutcome kind, EsimInstallStatus? s) {
        final attempt = EsimInstallAttempt(
          strategy: strategy,
          outcome: kind,
          status: s,
          errorCode: outcome.errorCode,
          message: outcome.message,
        );
        attempts.add(attempt);
        _emit(EsimInstallProgress(
          stage: EsimInstallStage.attemptFinished,
          strategy: strategy,
          attempt: attempt,
        ));
        return attempt;
      }

      switch (outcome.status) {
        case NativeInstallStatus.installed:
          record(EsimAttemptOutcome.completed, EsimInstallStatus.installed);
          return EsimInstallSucceeded(
            strategy: strategy,
            attempts: unmodifiable(attempts),
          );
        case NativeInstallStatus.launched:
          record(
            EsimAttemptOutcome.completed,
            EsimInstallStatus.launchedExternalFlow,
          );
          return EsimInstallLaunched(
            strategy: strategy,
            attempts: unmodifiable(attempts),
            url: strategy == EsimInstallStrategy.universalLink
                ? _linkFor(code, options)
                : null,
            handlerVerified: outcome.handlerVerified,
          );
        case NativeInstallStatus.verifyInSettings:
          record(
            EsimAttemptOutcome.completed,
            EsimInstallStatus.userFlowCompletedVerifyInSettings,
          );
          return EsimInstallNeedsVerification(
            strategy: strategy,
            attempts: unmodifiable(attempts),
            platformResultCode: outcome.platformCode,
            subscriptionChangeObserved: outcome.subscriptionChangeObserved,
          );
        case NativeInstallStatus.cancelled:
          record(EsimAttemptOutcome.completed, EsimInstallStatus.cancelled);
          return EsimInstallCancelled(
            strategy: strategy,
            attempts: unmodifiable(attempts),
          );
        case NativeInstallStatus.unavailable:
          record(EsimAttemptOutcome.unavailable, null);
          lastFailure = outcome;
        case NativeInstallStatus.failed:
          final errorCode = outcome.errorCode ?? EsimErrorCode.unknown;
          if (options.fallbackOn.contains(errorCode)) {
            record(EsimAttemptOutcome.failedFallingBack, EsimInstallStatus.failed);
            lastFailure = outcome;
            continue;
          }
          record(EsimAttemptOutcome.completed, EsimInstallStatus.failed);
          return EsimInstallFailed(
            strategy: strategy,
            attempts: unmodifiable(attempts),
            code: errorCode,
            message: outcome.message ?? 'eSIM installation failed.',
            platformCode: outcome.platformCode,
            detailedCode: outcome.detailedCode,
          );
      }
    }

    final allUnavailable =
        attempts.every((a) => a.outcome == EsimAttemptOutcome.unavailable);
    return EsimInstallFailed(
      strategy: lastStrategy,
      attempts: List.unmodifiable(attempts),
      code: allUnavailable || lastFailure == null
          ? EsimErrorCode.noStrategyAvailable
          : (lastFailure.errorCode ?? EsimErrorCode.unknown),
      message: attempts.isEmpty
          ? 'No installation strategy was configured.'
          : 'No strategy could install the profile: '
              '${attempts.map((a) => '${a.strategy.name}=${a.errorCode?.name}').join(', ')}.',
      platformCode: lastFailure?.platformCode,
      detailedCode: lastFailure?.detailedCode,
    );
  }

  Uri _linkFor(LpaActivationCode code, EsimInstallOptions options) => _isIos
      ? code.appleUniversalLink(encoding: options.linkEncoding)
      : code.androidUniversalLink(encoding: options.linkEncoding);

  Future<NativeInstallOutcome> _attempt(
    EsimInstallStrategy strategy,
    LpaActivationCode code,
    EsimInstallOptions options,
  ) async {
    final Map<String, Object?> arguments;
    switch (strategy) {
      case EsimInstallStrategy.universalLink:
        arguments = {
          'url': _linkFor(code, options).toString(),
          'requireNonBrowser': true,
        };
      case EsimInstallStrategy.systemLpa:
        if (!_isAndroid) {
          return const NativeInstallOutcome(
            status: NativeInstallStatus.unavailable,
            errorCode: EsimErrorCode.strategyNotSupported,
            message: 'The system LPA intent exists only on Android.',
          );
        }
        if (options.copyActivationCodeForManualEntry) {
          await Clipboard.setData(ClipboardData(text: code.activationCode));
        }
        arguments = {
          'useQrScanner': options.systemLpaUsesQrScanner,
          'fallbackToSettings': options.systemLpaFallsBackToSettings,
          'timeoutMs': options.timeout.inMilliseconds,
        };
      case EsimInstallStrategy.directApi:
        if (code.confirmationCodeRequired &&
            (options.confirmationCode == null ||
                options.confirmationCode!.isEmpty)) {
          return const NativeInstallOutcome(
            status: NativeInstallStatus.unavailable,
            errorCode: EsimErrorCode.invalidConfirmationCode,
            message: 'This activation code requires a confirmation code; pass '
                'EsimInstallOptions.confirmationCode for the direct API.',
          );
        }
        arguments = {
          // Android: DownloadableSubscription takes the SGP.22 code without
          // the "LPA:" QR prefix. iOS uses the separate fields below.
          'activationCode': code.encodedActivationCode,
          'smdpAddress': code.smdpAddress,
          'matchingId': code.matchingId,
          'oid': code.oid,
          'confirmationCode': options.confirmationCode,
          'switchAfterDownload': options.switchAfterDownload,
          'timeoutMs': options.timeout.inMilliseconds,
        };
    }

    try {
      return await _platform
          .install(strategy, arguments)
          .timeout(options.timeout + const Duration(seconds: 30));
    } on TimeoutException {
      return NativeInstallOutcome(
        status: NativeInstallStatus.failed,
        errorCode: EsimErrorCode.timeout,
        message: 'No result from ${strategy.name} within ${options.timeout}.',
      );
    } on MissingPluginException catch (e) {
      return NativeInstallOutcome(
        status: NativeInstallStatus.unavailable,
        errorCode: EsimErrorCode.strategyNotSupported,
        message: e.message ?? 'Plugin not registered.',
      );
    } on PlatformException catch (e) {
      final mapped = EsimErrorCode.fromWire(e.code);
      return NativeInstallOutcome(
        status: NativeInstallStatus.failed,
        errorCode:
            mapped == EsimErrorCode.unknown ? EsimErrorCode.platformError : mapped,
        message: e.message ?? e.code,
      );
    }
  }
}
