import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../models/esim_install_result.dart';
import 'unified_esim_platform_interface.dart';

/// The [UnifiedEsimPlatform] backed by a [MethodChannel].
class MethodChannelUnifiedEsim extends UnifiedEsimPlatform {
  /// Creates the implementation and starts listening for native callbacks.
  MethodChannelUnifiedEsim() {
    methodChannel.setMethodCallHandler(_handleNativeCall);
  }

  /// The channel name shared with the Android and iOS plugins.
  static const String channelName = 'dev.unifiedesim/unified_esim';

  /// The method channel.
  @visibleForTesting
  final MethodChannel methodChannel = const MethodChannel(channelName);

  final StreamController<NativeInstallProgress> _progress =
      StreamController<NativeInstallProgress>.broadcast();

  /// Native method names per strategy.
  static const Map<EsimInstallStrategy, String> installMethods = {
    EsimInstallStrategy.universalLink: 'installViaUniversalLink',
    EsimInstallStrategy.systemLpa: 'installViaSystemLpa',
    EsimInstallStrategy.directApi: 'installViaDirectApi',
  };

  Future<void> _handleNativeCall(MethodCall call) async {
    if (call.method != 'onInstallProgress') return;
    final args = call.arguments;
    if (args is! Map) return;
    final strategyName = args['strategy'];
    _progress.add(
      NativeInstallProgress(
        stage: '${args['stage']}',
        strategy: EsimInstallStrategy.values
            .where((s) => s.name == strategyName)
            .firstOrNull,
      ),
    );
  }

  @override
  Future<Map<Object?, Object?>> getCompatibilityDiagnostics({
    required bool queryCoreTelephony,
  }) async {
    final result = await methodChannel.invokeMapMethod<Object?, Object?>(
      'getCompatibilityDiagnostics',
      {'queryCoreTelephony': queryCoreTelephony},
    );
    return result ?? const {};
  }

  @override
  Future<Map<Object?, Object?>> getDeviceMetadata({
    required bool includeEid,
  }) async {
    final result = await methodChannel.invokeMapMethod<Object?, Object?>(
      'getDeviceMetadata',
      {'includeEid': includeEid},
    );
    return result ?? const {};
  }

  @override
  Future<NativeInstallOutcome> install(
    EsimInstallStrategy strategy,
    Map<String, Object?> arguments,
  ) async {
    final result = await methodChannel.invokeMapMethod<Object?, Object?>(
      installMethods[strategy]!,
      arguments,
    );
    return NativeInstallOutcome.fromMap(result ?? const {});
  }

  @override
  Future<String> openEsimSettings() async =>
      await methodChannel.invokeMethod<String>('openEsimSettings') ?? 'none';

  @override
  Stream<NativeInstallProgress> get nativeProgress => _progress.stream;
}
