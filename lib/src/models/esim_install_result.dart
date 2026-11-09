import 'package:flutter/foundation.dart' show immutable, listEquals;

import 'esim_error_code.dart';

/// The installation mechanisms `unified_esim` can use.
enum EsimInstallStrategy {
  /// Hand the activation code to the OS provisioning link: Apple's Universal
  /// Link on iOS 17.4+, Google's `esimsetup.android.com` link on Android.
  /// Needs no entitlements or carrier privileges.
  universalLink,

  /// Android only: open the system LPA UI with
  /// `EuiccManager.ACTION_START_EUICC_ACTIVATION` (Android 11+), falling back
  /// to the eSIM management screen. Documented by Android as a carrier-app
  /// action; the LPA may refuse other callers.
  systemLpa,

  /// Direct API provisioning: `EuiccManager.downloadSubscription` (Android,
  /// needs carrier authorization for the profile) or
  /// `CTCellularPlanProvisioning.addPlan` (iOS, needs the
  /// `com.apple.CommCenter.fine-grained` entitlement).
  directApi,
}

/// The coarse outcome of an installation.
enum EsimInstallStatus {
  /// The platform confirmed the profile was downloaded/installed.
  installed,

  /// The OS provisioning flow was handed the code; the outcome is reported
  /// to the user by the OS, not to the app.
  launchedExternalFlow,

  /// The system flow ended with an ambiguous result code (for example
  /// `RESULT_CANCELED`) but a subscription change was observed during the
  /// flow. Ask the user to confirm in Settings.
  userFlowCompletedVerifyInSettings,

  /// The user backed out.
  cancelled,

  /// The installation failed; see [EsimInstallFailed.code].
  failed,
}

/// Why a single strategy attempt ended.
enum EsimAttemptOutcome {
  /// The strategy produced a final result (success, cancel or hard failure).
  completed,

  /// The strategy could not run on this device; the engine may fall back.
  unavailable,

  /// The strategy failed in a way that allowed fallback.
  failedFallingBack,
}

/// A record of one strategy attempt, kept for diagnostics and analytics.
@immutable
class EsimInstallAttempt {
  /// Creates an attempt record.
  const EsimInstallAttempt({
    required this.strategy,
    required this.outcome,
    this.status,
    this.errorCode,
    this.message,
  });

  /// The strategy tried.
  final EsimInstallStrategy strategy;

  /// How the attempt ended.
  final EsimAttemptOutcome outcome;

  /// The status the strategy produced, if it produced one.
  final EsimInstallStatus? status;

  /// The error, when the attempt failed or was unavailable.
  final EsimErrorCode? errorCode;

  /// A human-readable explanation from the platform.
  final String? message;

  @override
  String toString() =>
      'EsimInstallAttempt(${strategy.name}: ${outcome.name}'
      '${errorCode == null ? '' : ', ${errorCode!.name}'})';

  @override
  bool operator ==(Object other) =>
      other is EsimInstallAttempt &&
      other.strategy == strategy &&
      other.outcome == outcome &&
      other.status == status &&
      other.errorCode == errorCode &&
      other.message == message;

  @override
  int get hashCode => Object.hash(strategy, outcome, status, errorCode, message);
}

/// The result of `UnifiedEsim.install`.
///
/// Switch over the subclasses for exhaustive handling:
///
/// ```dart
/// switch (result) {
///   case EsimInstallSucceeded():
///   case EsimInstallLaunched():
///   case EsimInstallNeedsVerification():
///   case EsimInstallCancelled():
///   case EsimInstallFailed(:final code):
/// }
/// ```
@immutable
sealed class EsimInstallResult {
  const EsimInstallResult({
    required this.strategy,
    required this.attempts,
  });

  /// The strategy that produced this result, or `null` if no strategy could
  /// run at all.
  final EsimInstallStrategy? strategy;

  /// Every attempt, in order, including unavailable strategies that were
  /// skipped.
  final List<EsimInstallAttempt> attempts;

  /// The coarse status.
  EsimInstallStatus get status;

  /// Whether the profile is known to be installed.
  bool get isInstalled => status == EsimInstallStatus.installed;

  @override
  bool operator ==(Object other) =>
      other is EsimInstallResult &&
      other.runtimeType == runtimeType &&
      other.strategy == strategy &&
      other.status == status &&
      listEquals(other.attempts, attempts);

  @override
  int get hashCode => Object.hash(runtimeType, strategy, Object.hashAll(attempts));
}

/// The platform confirmed the profile was installed.
final class EsimInstallSucceeded extends EsimInstallResult {
  /// Creates a success result.
  const EsimInstallSucceeded({
    required super.strategy,
    required super.attempts,
  });

  @override
  EsimInstallStatus get status => EsimInstallStatus.installed;

  @override
  String toString() => 'EsimInstallSucceeded(${strategy?.name})';
}

/// The OS flow was launched with the code; the OS shows the outcome.
final class EsimInstallLaunched extends EsimInstallResult {
  /// Creates a launched result.
  const EsimInstallLaunched({
    required super.strategy,
    required super.attempts,
    this.url,
    this.handlerVerified = false,
  });

  /// The provisioning link that was opened, if any.
  final Uri? url;

  /// Android: whether the OS guaranteed a non-browser handler took the link
  /// (`FLAG_ACTIVITY_REQUIRE_NON_BROWSER`, Android 11+).
  final bool handlerVerified;

  @override
  EsimInstallStatus get status => EsimInstallStatus.launchedExternalFlow;

  @override
  String toString() =>
      'EsimInstallLaunched(${strategy?.name}, verified: $handlerVerified)';
}

/// The system flow ended ambiguously; the user should verify in Settings.
final class EsimInstallNeedsVerification extends EsimInstallResult {
  /// Creates a needs-verification result.
  const EsimInstallNeedsVerification({
    required super.strategy,
    required super.attempts,
    this.platformResultCode,
    this.subscriptionChangeObserved = false,
  });

  /// The raw activity result code (Android), if any.
  final int? platformResultCode;

  /// Whether a subscription change was observed while the flow was open.
  final bool subscriptionChangeObserved;

  @override
  EsimInstallStatus get status =>
      EsimInstallStatus.userFlowCompletedVerifyInSettings;

  @override
  String toString() => 'EsimInstallNeedsVerification(${strategy?.name}, '
      'changeObserved: $subscriptionChangeObserved)';
}

/// The user backed out.
final class EsimInstallCancelled extends EsimInstallResult {
  /// Creates a cancelled result.
  const EsimInstallCancelled({
    required super.strategy,
    required super.attempts,
  });

  @override
  EsimInstallStatus get status => EsimInstallStatus.cancelled;

  @override
  String toString() => 'EsimInstallCancelled(${strategy?.name})';
}

/// The installation failed.
final class EsimInstallFailed extends EsimInstallResult {
  /// Creates a failure result.
  const EsimInstallFailed({
    required super.strategy,
    required super.attempts,
    required this.code,
    required this.message,
    this.platformCode,
    this.detailedCode,
  });

  /// The typed failure reason.
  final EsimErrorCode code;

  /// A human-readable explanation.
  final String message;

  /// Android: the `EMBEDDED_SUBSCRIPTION_RESULT_*` code or
  /// `EXTRA_EMBEDDED_SUBSCRIPTION_ERROR_CODE`; iOS: the raw
  /// `CTCellularPlanProvisioningAddPlanResult` value.
  final int? platformCode;

  /// Android: `EXTRA_EMBEDDED_SUBSCRIPTION_DETAILED_CODE`, for logging only.
  final int? detailedCode;

  @override
  EsimInstallStatus get status => EsimInstallStatus.failed;

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is EsimInstallFailed &&
      other.code == code &&
      other.platformCode == platformCode;

  @override
  int get hashCode => Object.hash(super.hashCode, code, platformCode);

  @override
  String toString() => 'EsimInstallFailed(${strategy?.name}, ${code.name}: '
      '$message)';
}
