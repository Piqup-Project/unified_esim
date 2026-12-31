import 'package:flutter/foundation.dart' show immutable;

import '../lpa/lpa_activation_code.dart';
import '../models/esim_error_code.dart';
import '../models/esim_install_result.dart';

/// Configuration for `UnifiedEsim.install`.
@immutable
class EsimInstallOptions {
  /// Creates options.
  ///
  /// The default strategy order suits apps **without** carrier privileges or
  /// Apple's carrier entitlement: the OS provisioning link first, then (on
  /// Android) the system LPA / eSIM settings UI. Add
  /// [EsimInstallStrategy.directApi] only if your app is carrier-authorized.
  const EsimInstallOptions({
    this.strategies = const [
      EsimInstallStrategy.universalLink,
      EsimInstallStrategy.systemLpa,
    ],
    this.fallbackOn = EsimErrorCode.strategyUnavailableCodes,
    this.confirmationCode,
    this.switchAfterDownload = true,
    this.systemLpaUsesQrScanner = true,
    this.systemLpaFallsBackToSettings = true,
    this.linkEncoding = LpaLinkEncoding.documented,
    this.timeout = const Duration(minutes: 10),
    this.copyActivationCodeForManualEntry = false,
  });

  /// Strategies to try, in order. Duplicates are ignored.
  final List<EsimInstallStrategy> strategies;

  /// Failure codes that move on to the next strategy instead of returning.
  /// Unavailable strategies always fall back.
  final Set<EsimErrorCode> fallbackOn;

  /// The confirmation code, when the activation code requires one. Used by
  /// [EsimInstallStrategy.directApi] on iOS and on Android 12+; the OS flows
  /// prompt the user instead.
  ///
  /// On Android 9–11 the public SDK cannot attach a code to a download, so it
  /// is not sent there: Android asks the user for it during the download.
  final String? confirmationCode;

  /// Android direct API: enable the profile right after download.
  final bool switchAfterDownload;

  /// Android system LPA: set `EuiccManager.EXTRA_USE_QR_SCANNER`.
  final bool systemLpaUsesQrScanner;

  /// Android system LPA: if `ACTION_START_EUICC_ACTIVATION` is unavailable,
  /// open the eSIM settings screen instead.
  final bool systemLpaFallsBackToSettings;

  /// Percent-encoding for provisioning links.
  final LpaLinkEncoding linkEncoding;

  /// Upper bound for long-running flows (system LPA, direct download).
  final Duration timeout;

  /// Copy the activation code to the clipboard before opening a manual
  /// system flow, so the user can paste it into "Enter code manually".
  final bool copyActivationCodeForManualEntry;

  /// A copy with the given fields replaced.
  EsimInstallOptions copyWith({
    List<EsimInstallStrategy>? strategies,
    Set<EsimErrorCode>? fallbackOn,
    String? confirmationCode,
    bool? switchAfterDownload,
    bool? systemLpaUsesQrScanner,
    bool? systemLpaFallsBackToSettings,
    LpaLinkEncoding? linkEncoding,
    Duration? timeout,
    bool? copyActivationCodeForManualEntry,
  }) =>
      EsimInstallOptions(
        strategies: strategies ?? this.strategies,
        fallbackOn: fallbackOn ?? this.fallbackOn,
        confirmationCode: confirmationCode ?? this.confirmationCode,
        switchAfterDownload: switchAfterDownload ?? this.switchAfterDownload,
        systemLpaUsesQrScanner:
            systemLpaUsesQrScanner ?? this.systemLpaUsesQrScanner,
        systemLpaFallsBackToSettings:
            systemLpaFallsBackToSettings ?? this.systemLpaFallsBackToSettings,
        linkEncoding: linkEncoding ?? this.linkEncoding,
        timeout: timeout ?? this.timeout,
        copyActivationCodeForManualEntry: copyActivationCodeForManualEntry ??
            this.copyActivationCodeForManualEntry,
      );
}

/// Stages reported on `UnifiedEsim.installProgress`.
enum EsimInstallStage {
  /// A strategy attempt is starting.
  attemptStarted,

  /// A strategy attempt finished (see [EsimInstallProgress.attempt]).
  attemptFinished,

  /// Native code reported an intermediate stage (see
  /// [EsimInstallProgress.nativeStage]), e.g. `resolutionStarted`.
  native,

  /// The whole installation finished (see [EsimInstallProgress.result]).
  completed,
}

/// A progress event for an installation.
@immutable
class EsimInstallProgress {
  /// Creates an event.
  const EsimInstallProgress({
    required this.stage,
    this.strategy,
    this.attempt,
    this.nativeStage,
    this.result,
  });

  /// The stage.
  final EsimInstallStage stage;

  /// The strategy concerned, if any.
  final EsimInstallStrategy? strategy;

  /// The finished attempt, for [EsimInstallStage.attemptFinished].
  final EsimInstallAttempt? attempt;

  /// The native stage name, for [EsimInstallStage.native].
  final String? nativeStage;

  /// The final result, for [EsimInstallStage.completed].
  final EsimInstallResult? result;

  @override
  String toString() => 'EsimInstallProgress(${stage.name}'
      '${strategy == null ? '' : ', ${strategy!.name}'}'
      '${nativeStage == null ? '' : ', $nativeStage'})';
}
