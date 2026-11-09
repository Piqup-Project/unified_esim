import 'package:flutter/foundation.dart' show immutable;

/// The product family of an Apple device identifier.
enum IosDeviceFamily {
  /// `iPhoneN,M`.
  iPhone,

  /// `iPadN,M`.
  iPad,

  /// `iPodN,M`.
  iPod,

  /// Simulator architectures (`arm64`, `x86_64`), Macs and anything else.
  other,
}

/// Whether a model can install an eSIM.
enum IosEsimCapability {
  /// The model has eSIM (cellular iPhones XS/XR and later, cellular iPads
  /// from 2018 onward).
  capable,

  /// The model has no eSIM (Wi-Fi-only iPads, older devices, iPods).
  notCapable,

  /// The identifier is not known and no safe rule applies.
  unknown,
}

/// What the registry knows about one identifier.
@immutable
class IosDeviceInfo {
  /// Creates a record.
  const IosDeviceInfo({
    required this.identifier,
    required this.family,
    required this.capability,
    this.name,
    this.isKnown = false,
    this.isEsimOnly = false,
  });

  /// The machine identifier, e.g. `iPhone17,3`.
  final String identifier;

  /// The product family.
  final IosDeviceFamily family;

  /// The eSIM verdict.
  final IosEsimCapability capability;

  /// Marketing name, when known.
  final String? name;

  /// Whether the identifier is explicitly listed (as opposed to inferred by a
  /// rule).
  final bool isKnown;

  /// Whether the model has no physical SIM slot anywhere (so regional
  /// dual-physical-SIM variants do not exist).
  final bool isEsimOnly;

  @override
  String toString() =>
      'IosDeviceInfo($identifier, ${name ?? 'unnamed'}, ${capability.name}'
      '${isKnown ? '' : ', inferred'})';
}

/// An extensible registry of eSIM-capable Apple devices.
///
/// Rules, in order:
/// 1. App-supplied [additionalNotCapable] / [additionalCapable] win.
/// 2. Explicitly listed identifiers.
/// 3. iPhone: major ≥ 11 (iPhone XS/XR onward) is capable; newer, unlisted
///    majors are inferred capable (Apple has shipped eSIM in every iPhone
///    since 2018) and flagged as not known.
/// 4. iPad: major ≤ 7 and not listed is not capable (pre-2019 hardware);
///    anything else unlisted is [IosEsimCapability.unknown]: Apple's iPad
///    numbering does not reliably encode Wi-Fi vs cellular.
/// 5. Everything else (iPod, simulator architectures, Macs) is not capable.
@immutable
class IosEsimDeviceRegistry {
  /// Creates a registry, optionally extended by the app.
  const IosEsimDeviceRegistry({
    this.additionalCapable = const {},
    this.additionalNotCapable = const {},
    this.additionalNames = const {},
  });

  /// Identifiers the app wants treated as eSIM-capable (e.g. a model released
  /// after this package version).
  final Set<String> additionalCapable;

  /// Identifiers the app wants treated as not eSIM-capable. Takes priority
  /// over everything else.
  final Set<String> additionalNotCapable;

  /// Extra marketing names for diagnostics.
  final Map<String, String> additionalNames;

  /// The highest iPhone major this registry lists explicitly.
  static const int latestKnownIPhoneMajor = 18;

  /// The highest iPad major this registry lists explicitly.
  static const int latestKnownIPadMajor = 17;

  /// iPhones with no SIM slot in any market.
  static const Set<String> esimOnlyModels = {'iPhone18,4'};

  /// Explicitly listed eSIM-capable models and their names.
  static const Map<String, String> capableModels = {
    // iPhone (2018 →)
    'iPhone11,2': 'iPhone XS',
    'iPhone11,4': 'iPhone XS Max',
    'iPhone11,6': 'iPhone XS Max',
    'iPhone11,8': 'iPhone XR',
    'iPhone12,1': 'iPhone 11',
    'iPhone12,3': 'iPhone 11 Pro',
    'iPhone12,5': 'iPhone 11 Pro Max',
    'iPhone12,8': 'iPhone SE (2nd generation)',
    'iPhone13,1': 'iPhone 12 mini',
    'iPhone13,2': 'iPhone 12',
    'iPhone13,3': 'iPhone 12 Pro',
    'iPhone13,4': 'iPhone 12 Pro Max',
    'iPhone14,2': 'iPhone 13 Pro',
    'iPhone14,3': 'iPhone 13 Pro Max',
    'iPhone14,4': 'iPhone 13 mini',
    'iPhone14,5': 'iPhone 13',
    'iPhone14,6': 'iPhone SE (3rd generation)',
    'iPhone14,7': 'iPhone 14',
    'iPhone14,8': 'iPhone 14 Plus',
    'iPhone15,2': 'iPhone 14 Pro',
    'iPhone15,3': 'iPhone 14 Pro Max',
    'iPhone15,4': 'iPhone 15',
    'iPhone15,5': 'iPhone 15 Plus',
    'iPhone16,1': 'iPhone 15 Pro',
    'iPhone16,2': 'iPhone 15 Pro Max',
    'iPhone17,1': 'iPhone 16 Pro',
    'iPhone17,2': 'iPhone 16 Pro Max',
    'iPhone17,3': 'iPhone 16',
    'iPhone17,4': 'iPhone 16 Plus',
    'iPhone17,5': 'iPhone 16e',
    'iPhone18,1': 'iPhone 17 Pro',
    'iPhone18,2': 'iPhone 17 Pro Max',
    'iPhone18,3': 'iPhone 17',
    'iPhone18,4': 'iPhone Air',
    // Cellular iPads with eSIM (Apple's list: iPad Pro 11", iPad Pro 12.9"
    // 3rd gen+, iPad Air 3rd gen+, iPad 7th gen+, iPad mini 5th gen+).
    'iPad7,12': 'iPad (7th generation) Wi-Fi + Cellular',
    'iPad8,3': 'iPad Pro 11-inch (1st generation) Wi-Fi + Cellular',
    'iPad8,4': 'iPad Pro 11-inch (1st generation) Wi-Fi + Cellular',
    'iPad8,7': 'iPad Pro 12.9-inch (3rd generation) Wi-Fi + Cellular',
    'iPad8,8': 'iPad Pro 12.9-inch (3rd generation) Wi-Fi + Cellular',
    'iPad8,10': 'iPad Pro 11-inch (2nd generation) Wi-Fi + Cellular',
    'iPad8,12': 'iPad Pro 12.9-inch (4th generation) Wi-Fi + Cellular',
    'iPad11,2': 'iPad mini (5th generation) Wi-Fi + Cellular',
    'iPad11,4': 'iPad Air (3rd generation) Wi-Fi + Cellular',
    'iPad11,7': 'iPad (8th generation) Wi-Fi + Cellular',
    'iPad12,2': 'iPad (9th generation) Wi-Fi + Cellular',
    'iPad13,2': 'iPad Air (4th generation) Wi-Fi + Cellular',
    'iPad13,6': 'iPad Pro 11-inch (3rd generation) Wi-Fi + Cellular',
    'iPad13,7': 'iPad Pro 11-inch (3rd generation) Wi-Fi + Cellular',
    'iPad13,10': 'iPad Pro 12.9-inch (5th generation) Wi-Fi + Cellular',
    'iPad13,11': 'iPad Pro 12.9-inch (5th generation) Wi-Fi + Cellular',
    'iPad13,17': 'iPad Air (5th generation) Wi-Fi + Cellular',
    'iPad13,19': 'iPad (10th generation) Wi-Fi + Cellular',
    'iPad14,2': 'iPad mini (6th generation) Wi-Fi + Cellular',
    'iPad14,4': 'iPad Pro 11-inch (4th generation) Wi-Fi + Cellular',
    'iPad14,6': 'iPad Pro 12.9-inch (6th generation) Wi-Fi + Cellular',
    'iPad14,9': 'iPad Air 11-inch (M2) Wi-Fi + Cellular',
    'iPad14,11': 'iPad Air 13-inch (M2) Wi-Fi + Cellular',
    'iPad15,4': 'iPad Air 11-inch (M3) Wi-Fi + Cellular',
    'iPad15,6': 'iPad Air 13-inch (M3) Wi-Fi + Cellular',
    'iPad15,8': 'iPad (A16) Wi-Fi + Cellular',
    'iPad16,2': 'iPad mini (A17 Pro) Wi-Fi + Cellular',
    'iPad16,4': 'iPad Pro 11-inch (M4) Wi-Fi + Cellular',
    'iPad16,6': 'iPad Pro 13-inch (M4) Wi-Fi + Cellular',
    'iPad16,9': 'iPad Air 11-inch (M4) Wi-Fi + Cellular',
    'iPad16,11': 'iPad Air 13-inch (M4) Wi-Fi + Cellular',
    'iPad17,2': 'iPad Pro 11-inch (M5) Wi-Fi + Cellular',
    'iPad17,4': 'iPad Pro 13-inch (M5) Wi-Fi + Cellular',
  };

  /// Explicitly listed models without eSIM (Wi-Fi-only siblings of the
  /// cellular iPads above), so they report "not capable" instead of
  /// "unknown".
  static const Map<String, String> notCapableModels = {
    'iPad7,11': 'iPad (7th generation) Wi-Fi',
    'iPad8,1': 'iPad Pro 11-inch (1st generation) Wi-Fi',
    'iPad8,2': 'iPad Pro 11-inch (1st generation) Wi-Fi',
    'iPad8,5': 'iPad Pro 12.9-inch (3rd generation) Wi-Fi',
    'iPad8,6': 'iPad Pro 12.9-inch (3rd generation) Wi-Fi',
    'iPad8,9': 'iPad Pro 11-inch (2nd generation) Wi-Fi',
    'iPad8,11': 'iPad Pro 12.9-inch (4th generation) Wi-Fi',
    'iPad11,1': 'iPad mini (5th generation) Wi-Fi',
    'iPad11,3': 'iPad Air (3rd generation) Wi-Fi',
    'iPad11,6': 'iPad (8th generation) Wi-Fi',
    'iPad12,1': 'iPad (9th generation) Wi-Fi',
    'iPad13,1': 'iPad Air (4th generation) Wi-Fi',
    'iPad13,4': 'iPad Pro 11-inch (3rd generation) Wi-Fi',
    'iPad13,5': 'iPad Pro 11-inch (3rd generation) Wi-Fi',
    'iPad13,8': 'iPad Pro 12.9-inch (5th generation) Wi-Fi',
    'iPad13,9': 'iPad Pro 12.9-inch (5th generation) Wi-Fi',
    'iPad13,16': 'iPad Air (5th generation) Wi-Fi',
    'iPad13,18': 'iPad (10th generation) Wi-Fi',
    'iPad14,1': 'iPad mini (6th generation) Wi-Fi',
    'iPad14,3': 'iPad Pro 11-inch (4th generation) Wi-Fi',
    'iPad14,5': 'iPad Pro 12.9-inch (6th generation) Wi-Fi',
    'iPad14,8': 'iPad Air 11-inch (M2) Wi-Fi',
    'iPad14,10': 'iPad Air 13-inch (M2) Wi-Fi',
    'iPad15,3': 'iPad Air 11-inch (M3) Wi-Fi',
    'iPad15,5': 'iPad Air 13-inch (M3) Wi-Fi',
    'iPad15,7': 'iPad (A16) Wi-Fi',
    'iPad16,1': 'iPad mini (A17 Pro) Wi-Fi',
    'iPad16,3': 'iPad Pro 11-inch (M4) Wi-Fi',
    'iPad16,5': 'iPad Pro 13-inch (M4) Wi-Fi',
    'iPad16,8': 'iPad Air 11-inch (M4) Wi-Fi',
    'iPad16,10': 'iPad Air 13-inch (M4) Wi-Fi',
    'iPad17,1': 'iPad Pro 11-inch (M5) Wi-Fi',
    'iPad17,3': 'iPad Pro 13-inch (M5) Wi-Fi',
  };

  static final RegExp _identifier = RegExp(r'^(iPhone|iPad|iPod)(\d+),(\d+)$');

  /// Looks up [identifier].
  IosDeviceInfo lookup(String identifier) {
    final id = identifier.trim();
    final match = _identifier.firstMatch(id);
    final family = switch (match?.group(1)) {
      'iPhone' => IosDeviceFamily.iPhone,
      'iPad' => IosDeviceFamily.iPad,
      'iPod' => IosDeviceFamily.iPod,
      _ => IosDeviceFamily.other,
    };
    final name =
        additionalNames[id] ?? capableModels[id] ?? notCapableModels[id];

    IosDeviceInfo info(IosEsimCapability capability, {required bool known}) =>
        IosDeviceInfo(
          identifier: id,
          family: family,
          capability: capability,
          name: name,
          isKnown: known,
          isEsimOnly: esimOnlyModels.contains(id),
        );

    if (additionalNotCapable.contains(id)) {
      return info(IosEsimCapability.notCapable, known: true);
    }
    if (additionalCapable.contains(id)) {
      return info(IosEsimCapability.capable, known: true);
    }
    if (capableModels.containsKey(id)) {
      return info(IosEsimCapability.capable, known: true);
    }
    if (notCapableModels.containsKey(id)) {
      return info(IosEsimCapability.notCapable, known: true);
    }
    if (match == null) return info(IosEsimCapability.notCapable, known: false);

    final major = int.parse(match.group(2)!);
    switch (family) {
      case IosDeviceFamily.iPhone:
        if (major < 11) return info(IosEsimCapability.notCapable, known: true);
        // A listed major with an unlisted minor (e.g. a mid-cycle model) or
        // a future major: every iPhone since 2018 has eSIM.
        return info(IosEsimCapability.capable, known: false);
      case IosDeviceFamily.iPad:
        if (major <= 7) return info(IosEsimCapability.notCapable, known: true);
        return info(IosEsimCapability.unknown, known: false);
      case IosDeviceFamily.iPod:
      case IosDeviceFamily.other:
        return info(IosEsimCapability.notCapable, known: true);
    }
  }
}
