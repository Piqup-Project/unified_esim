import 'package:flutter/foundation.dart' show immutable;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../models/esim_error_code.dart';
import '../models/esim_install_result.dart';
import 'method_channel_unified_esim.dart';

/// What native code reports for one strategy attempt.
enum NativeInstallStatus {
  /// Confirmed installed.
  installed,

  /// Handed off to an OS flow.
  launched,

  /// Ambiguous system-flow result with an observed subscription change.
  verifyInSettings,

  /// The user cancelled.
  cancelled,

  /// Hard failure.
  failed,

  /// The strategy cannot run on this device.
  unavailable,
}

/// The decoded native response to an install call.
@immutable
class NativeInstallOutcome {
  /// Creates an outcome.
  const NativeInstallOutcome({
    required this.status,
    this.errorCode,
    this.message,
    this.platformCode,
    this.detailedCode,
    this.handlerVerified = false,
    this.subscriptionChangeObserved = false,
  });

  /// Decodes the map native code returns.
  factory NativeInstallOutcome.fromMap(Map<Object?, Object?> map) {
    final statusName = map['status'];
    final status = NativeInstallStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => NativeInstallStatus.failed,
    );
    final code = map['errorCode'];
    return NativeInstallOutcome(
      status: status,
      errorCode: code != null
          ? EsimErrorCode.fromWire(code)
          : switch (status) {
              NativeInstallStatus.failed => EsimErrorCode.unknown,
              NativeInstallStatus.unavailable =>
                EsimErrorCode.strategyNotSupported,
              _ => null,
            },
      message: map['message'] as String?,
      platformCode: (map['platformCode'] as num?)?.toInt(),
      detailedCode: (map['detailedCode'] as num?)?.toInt(),
      handlerVerified: map['handlerVerified'] == true,
      subscriptionChangeObserved: map['subscriptionChangeObserved'] == true,
    );
  }

  /// The status.
  final NativeInstallStatus status;

  /// The error for `failed` / `unavailable`.
  final EsimErrorCode? errorCode;

  /// A human-readable explanation.
  final String? message;

  /// Raw platform result code.
  final int? platformCode;

  /// Android detailed code (logging only).
  final int? detailedCode;

  /// Android: a non-browser handler was guaranteed for the link.
  final bool handlerVerified;

  /// Android: a subscription change was seen during the system flow.
  final bool subscriptionChangeObserved;
}

/// A progress notification emitted by native code during a long-running
/// strategy (e.g. `resolutionStarted`, `awaitingUserFlow`).
@immutable
class NativeInstallProgress {
  /// Creates a progress event.
  const NativeInstallProgress({required this.stage, this.strategy});

  /// The native stage name.
  final String stage;

  /// The strategy the stage belongs to, when native code sends it.
  final EsimInstallStrategy? strategy;
}

/// The platform interface that native implementations fulfil.
abstract class UnifiedEsimPlatform extends PlatformInterface {
  /// Constructs the interface.
  UnifiedEsimPlatform() : super(token: _token);

  static final Object _token = Object();

  static UnifiedEsimPlatform _instance = MethodChannelUnifiedEsim();

  /// The active implementation; defaults to [MethodChannelUnifiedEsim].
  static UnifiedEsimPlatform get instance => _instance;

  /// Replaces the implementation (tests, alternative backends).
  static set instance(UnifiedEsimPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  /// Raw compatibility facts. On iOS, CoreTelephony is called only when
  /// [queryCoreTelephony] is true.
  Future<Map<Object?, Object?>> getCompatibilityDiagnostics({
    required bool queryCoreTelephony,
  });

  /// Raw eUICC / carrier metadata.
  Future<Map<Object?, Object?>> getDeviceMetadata({required bool includeEid});

  /// Runs one installation strategy and returns its outcome.
  Future<NativeInstallOutcome> install(
    EsimInstallStrategy strategy,
    Map<String, Object?> arguments,
  );

  /// Opens the most specific eSIM / cellular settings screen available and
  /// returns the target's wire name.
  Future<String> openEsimSettings();

  /// Progress events from native code.
  Stream<NativeInstallProgress> get nativeProgress;
}
