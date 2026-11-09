// On-device smoke tests: they talk to the real native plugin, so run them on a
// phone or emulator with `flutter test integration_test` from `example/`.

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:unified_esim/unified_esim.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('compatibility check returns diagnostics without throwing',
      (tester) async {
    final result = await UnifiedEsim().checkCompatibility();
    expect(result.status.osVersion, isNotEmpty);
  });

  testWidgets('metadata is readable without special permissions',
      (tester) async {
    final metadata = await UnifiedEsim().getDeviceMetadata();
    expect(metadata.platform, isNot(EsimPlatform.other));
  });
}
