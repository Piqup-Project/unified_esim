import 'package:flutter/foundation.dart' show immutable;

import 'esim_compatibility.dart';
import 'esim_error_code.dart';

/// A subscription the app can see without privileged permissions.
///
/// On Android this comes from `SubscriptionManager.getAccessibleSubscriptionInfoList()`,
/// which only lists subscriptions the app has carrier privileges for.
@immutable
class EsimAccessibleSubscription {
  /// Creates a subscription record.
  const EsimAccessibleSubscription({
    required this.subscriptionId,
    this.displayName,
    this.carrierName,
    this.countryIso,
    this.isEmbedded = false,
  });

  /// Decodes the map sent by the Android plugin.
  factory EsimAccessibleSubscription.fromMap(Map<Object?, Object?> map) =>
      EsimAccessibleSubscription(
        subscriptionId: (map['subscriptionId'] as num?)?.toInt() ?? -1,
        displayName: map['displayName'] as String?,
        carrierName: map['carrierName'] as String?,
        countryIso: map['countryIso'] as String?,
        isEmbedded: map['isEmbedded'] == true,
      );

  /// `SubscriptionInfo.getSubscriptionId()`.
  final int subscriptionId;

  /// `SubscriptionInfo.getDisplayName()`.
  final String? displayName;

  /// `SubscriptionInfo.getCarrierName()`.
  final String? carrierName;

  /// `SubscriptionInfo.getCountryIso()`.
  final String? countryIso;

  /// `SubscriptionInfo.isEmbedded()`.
  final bool isEmbedded;
}

/// eUICC and cellular metadata that is readable without private APIs.
///
/// Every field is optional: what is available depends on OS version,
/// permissions and carrier privileges.
@immutable
class EsimDeviceMetadata {
  /// Creates metadata.
  const EsimDeviceMetadata({
    required this.platform,
    this.eid,
    this.eidUnavailableReason,
    this.euiccOsVersion,
    this.hasCarrierPrivileges,
    this.activeModemCount,
    this.simOperatorName,
    this.simCountryIso,
    this.networkOperatorName,
    this.networkCountryIso,
    this.accessibleSubscriptions = const [],
    this.radioAccessTechnologies = const {},
  });

  /// Decodes the map sent by either native plugin.
  factory EsimDeviceMetadata.fromMap(
    EsimPlatform platform,
    Map<Object?, Object?> map,
  ) {
    final subs = (map['accessibleSubscriptions'] as List<Object?>?) ?? const [];
    final rats =
        (map['radioAccessTechnologies'] as Map<Object?, Object?>?) ?? const {};
    final eidError = map['eidError'];
    return EsimDeviceMetadata(
      platform: platform,
      eid: map['eid'] as String?,
      eidUnavailableReason:
          eidError == null ? null : EsimErrorCode.fromWire(eidError),
      euiccOsVersion: map['euiccOsVersion'] as String?,
      hasCarrierPrivileges: map['hasCarrierPrivileges'] as bool?,
      activeModemCount: (map['activeModemCount'] as num?)?.toInt(),
      simOperatorName: _nonEmpty(map['simOperatorName']),
      simCountryIso: _nonEmpty(map['simCountryIso']),
      networkOperatorName: _nonEmpty(map['networkOperatorName']),
      networkCountryIso: _nonEmpty(map['networkCountryIso']),
      accessibleSubscriptions: List.unmodifiable(
        subs.whereType<Map<Object?, Object?>>().map(
              EsimAccessibleSubscription.fromMap,
            ),
      ),
      radioAccessTechnologies: Map.unmodifiable({
        for (final entry in rats.entries)
          if (entry.key is String && entry.value is String)
            entry.key! as String: entry.value! as String,
      }),
    );
  }

  static String? _nonEmpty(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;

  /// The platform described.
  final EsimPlatform platform;

  /// Android: `EuiccManager.getEid()`. Needs carrier privileges on the active
  /// subscription; `null` otherwise. Always `null` on iOS (no public API).
  final String? eid;

  /// Why [eid] is `null`, when known (e.g.
  /// [EsimErrorCode.carrierPrivilegeMissing]).
  final EsimErrorCode? eidUnavailableReason;

  /// Android: `EuiccManager.getEuiccInfo()?.osVersion`.
  final String? euiccOsVersion;

  /// Android: `TelephonyManager.hasCarrierPrivileges()`.
  final bool? hasCarrierPrivileges;

  /// Android 11+: `TelephonyManager.getActiveModemCount()`.
  final int? activeModemCount;

  /// Android: `TelephonyManager.getSimOperatorName()`.
  final String? simOperatorName;

  /// Android: `TelephonyManager.getSimCountryIso()`.
  final String? simCountryIso;

  /// Android: `TelephonyManager.getNetworkOperatorName()`.
  final String? networkOperatorName;

  /// Android: `TelephonyManager.getNetworkCountryIso()`.
  final String? networkCountryIso;

  /// Android: subscriptions the app holds carrier privileges for.
  final List<EsimAccessibleSubscription> accessibleSubscriptions;

  /// iOS: `CTTelephonyNetworkInfo.serviceCurrentRadioAccessTechnology`,
  /// keyed by service identifier. (Carrier names are not exposed: `CTCarrier`
  /// is deprecated and returns placeholder values since iOS 16.4.)
  final Map<String, String> radioAccessTechnologies;
}

/// Which settings screen `UnifiedEsim.openEsimSettings` opened.
enum EsimSettingsTarget {
  /// Android `EuiccManager.ACTION_MANAGE_EMBEDDED_SUBSCRIPTIONS` (eSIM list).
  embeddedSubscriptions,

  /// Android `Settings.ACTION_NETWORK_OPERATOR_SETTINGS`.
  networkOperatorSettings,

  /// Android `Settings.ACTION_WIRELESS_SETTINGS`.
  wirelessSettings,

  /// Android `Settings.ACTION_SETTINGS`.
  systemSettings,

  /// iOS `UIApplication.openSettingsURLString`: the app's own page in
  /// Settings. iOS has no public deep link to Cellular settings.
  appSettings,

  /// Nothing could be opened.
  none,
}
