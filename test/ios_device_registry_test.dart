import 'package:flutter_test/flutter_test.dart';
import 'package:unified_esim/unified_esim.dart';

void main() {
  const registry = IosEsimDeviceRegistry();

  IosEsimCapability capability(String id) => registry.lookup(id).capability;

  test('every listed iPhone from XS onward is capable and known', () {
    for (final id in [
      'iPhone11,2', 'iPhone11,8', 'iPhone12,8', 'iPhone14,6', 'iPhone17,1',
      'iPhone17,3', 'iPhone17,5', 'iPhone18,1', 'iPhone18,3', 'iPhone18,4',
    ]) {
      final info = registry.lookup(id);
      expect(info.capability, IosEsimCapability.capable, reason: id);
      expect(info.isKnown, isTrue, reason: id);
      expect(info.family, IosDeviceFamily.iPhone);
      expect(info.name, isNotNull, reason: id);
    }
  });

  test('iPhone 16 / 16e / 17 / Air are named correctly', () {
    expect(registry.lookup('iPhone17,3').name, 'iPhone 16');
    expect(registry.lookup('iPhone17,5').name, 'iPhone 16e');
    expect(registry.lookup('iPhone18,3').name, 'iPhone 17');
    expect(registry.lookup('iPhone18,4').name, 'iPhone Air');
    expect(registry.lookup('iPhone18,4').isEsimOnly, isTrue);
    expect(registry.lookup('iPhone17,3').isEsimOnly, isFalse);
  });

  test('iPhone X and older are not capable', () {
    for (final id in ['iPhone10,3', 'iPhone10,6', 'iPhone9,1', 'iPhone8,4']) {
      expect(capability(id), IosEsimCapability.notCapable, reason: id);
    }
  });

  test('unlisted and future iPhones are inferred capable, not known', () {
    for (final id in ['iPhone18,5', 'iPhone19,1', 'iPhone25,9']) {
      final info = registry.lookup(id);
      expect(info.capability, IosEsimCapability.capable, reason: id);
      expect(info.isKnown, isFalse, reason: id);
    }
  });

  test('cellular iPads are capable; their Wi-Fi siblings are not', () {
    const pairs = {
      'iPad7,12': 'iPad7,11',
      'iPad8,3': 'iPad8,1',
      'iPad13,2': 'iPad13,1',
      'iPad13,6': 'iPad13,4',
      'iPad14,2': 'iPad14,1', // iPad mini 6 (missed by esim_manager)
      'iPad15,4': 'iPad15,3', // iPad Air M3 (missed by esim_manager)
      'iPad15,8': 'iPad15,7', // iPad (A16)
      'iPad16,9': 'iPad16,8', // iPad Air M4
      'iPad17,2': 'iPad17,1', // iPad Pro M5
    };
    pairs.forEach((cellular, wifi) {
      expect(capability(cellular), IosEsimCapability.capable, reason: cellular);
      expect(capability(wifi), IosEsimCapability.notCapable, reason: wifi);
    });
  });

  test('pre-2019 iPads are not capable; unknown modern iPads are unknown', () {
    expect(capability('iPad6,8'), IosEsimCapability.notCapable);
    expect(capability('iPad7,2'), IosEsimCapability.notCapable);
    expect(capability('iPad16,7'), IosEsimCapability.unknown);
    expect(capability('iPad18,2'), IosEsimCapability.unknown);
  });

  test('iPods, simulator architectures and garbage are not capable', () {
    for (final id in ['iPod9,1', 'arm64', 'x86_64', 'MacBookPro18,3', '']) {
      expect(capability(id), IosEsimCapability.notCapable, reason: id);
    }
  });

  test('identifiers are matched exactly, never as substrings', () {
    // flutter_esim used `identifier.contains(model)`.
    expect(capability('iPad13,1'), IosEsimCapability.notCapable);
    expect(capability('iPad13,10'), IosEsimCapability.capable);
  });

  test('app overrides win, exclusion first', () {
    const custom = IosEsimDeviceRegistry(
      additionalCapable: {'iPad18,1', 'iPhone17,3'},
      additionalNotCapable: {'iPhone17,3'},
      additionalNames: {'iPad18,1': 'Future iPad'},
    );
    expect(custom.lookup('iPad18,1').capability, IosEsimCapability.capable);
    expect(custom.lookup('iPad18,1').name, 'Future iPad');
    expect(custom.lookup('iPhone17,3').capability, IosEsimCapability.notCapable);
  });

  test('capable and not-capable tables never overlap', () {
    final overlap = IosEsimDeviceRegistry.capableModels.keys
        .toSet()
        .intersection(IosEsimDeviceRegistry.notCapableModels.keys.toSet());
    expect(overlap, isEmpty);
  });
}
