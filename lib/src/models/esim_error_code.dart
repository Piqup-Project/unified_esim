/// Every failure mode `unified_esim` reports.
///
/// Native code sends the [wireName] of a code; unknown names decode to
/// [EsimErrorCode.unknown] so older Dart code keeps working with newer native
/// code.
enum EsimErrorCode {
  /// The device has no eSIM hardware (Android: no `FEATURE_TELEPHONY_EUICC`;
  /// iOS: model not eSIM-capable).
  unsupportedDevice('unsupportedDevice'),

  /// The OS version is too old for the requested operation, e.g. Android < 9,
  /// `ACTION_START_EUICC_ACTIVATION` below Android 11, or the Apple Universal
  /// Link below iOS 17.4.
  unsupportedOsVersion('unsupportedOsVersion'),

  /// The requested strategy does not exist on this platform (e.g. the system
  /// LPA intent on iOS).
  strategyNotSupported('strategyNotSupported'),

  /// `EuiccManager` is unavailable (the framework returned `null`).
  euiccUnavailable('euiccUnavailable'),

  /// eSIM hardware exists but embedded subscriptions are turned off, for
  /// example by a carrier restriction from an inserted physical SIM.
  euiccDisabled('euiccDisabled'),

  /// The activation code is malformed, or the SM-DP+ rejected it.
  invalidActivationCode('invalidActivationCode'),

  /// The confirmation code was wrong or missing.
  invalidConfirmationCode('invalidConfirmationCode'),

  /// The user backed out of the system flow.
  userCancelled('userCancelled'),

  /// Android: the app is not authorized for this profile (carrier
  /// privileges / profile access rules). See `EuiccManager.downloadSubscription`.
  carrierPrivilegeMissing('carrierPrivilegeMissing'),

  /// iOS: the app lacks `com.apple.CommCenter.fine-grained`
  /// (`public-cellular-plan`), or CoreTelephony refused the request.
  entitlementMissing('entitlementMissing'),

  /// The device is carrier-locked to a different operator.
  carrierLocked('carrierLocked'),

  /// The profile's carrier is not compatible with this device.
  incompatibleCarrier('incompatibleCarrier'),

  /// The eUICC has no room for another profile.
  insufficientMemory('insufficientMemory'),

  /// Network, timeout or SM-DP+ server error while downloading the profile.
  smdpOrNetworkError('smdpOrNetworkError'),

  /// The profile downloaded but could not be installed or enabled.
  profileInstallFailed('profileInstallFailed'),

  /// Another eUICC operation is in progress.
  operationBusy('operationBusy'),

  /// A resolvable error occurred, but the resolution flow failed or could not
  /// be started.
  resolutionFailed('resolutionFailed'),

  /// The operation needs a foreground Activity (Android) and none is attached.
  noForegroundActivity('noForegroundActivity'),

  /// No system component can handle the provisioning link or intent.
  noHandler('noHandler'),

  /// The link or intent could not be launched for another reason.
  launchFailed('launchFailed'),

  /// The platform did not report a result in time.
  timeout('timeout'),

  /// Another installation started by this plugin is still running.
  alreadyInProgress('alreadyInProgress'),

  /// Every configured strategy was unavailable on this device.
  noStrategyAvailable('noStrategyAvailable'),

  /// A platform error with no more specific mapping.
  platformError('platformError'),

  /// An unrecognized error code.
  unknown('unknown');

  const EsimErrorCode(this.wireName);

  /// The string native code uses for this error.
  final String wireName;

  /// Decodes a [wireName]; unrecognized or null values become [unknown].
  static EsimErrorCode fromWire(Object? value) {
    for (final code in values) {
      if (code.wireName == value) return code;
    }
    return EsimErrorCode.unknown;
  }

  /// Errors that mean "this strategy cannot work here", as opposed to "the
  /// user or the network said no". The install engine falls back to the next
  /// strategy only for these by default.
  static const Set<EsimErrorCode> strategyUnavailableCodes = {
    unsupportedOsVersion,
    strategyNotSupported,
    euiccUnavailable,
    carrierPrivilegeMissing,
    entitlementMissing,
    noHandler,
  };
}
