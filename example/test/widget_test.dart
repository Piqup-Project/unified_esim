import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unified_esim/unified_esim.dart';
import 'package:unified_esim_example/main.dart';

void main() {
  const channel = MethodChannel(MethodChannelUnifiedEsim.channelName);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getCompatibilityDiagnostics':
          return {
            'platform': 'android',
            'sdkInt': 36,
            'hasEuiccFeature': true,
            'euiccManagerAvailable': true,
            'isEuiccEnabled': true,
            'euiccOsVersion': '2.2.0',
            'canStartEuiccActivation': true,
          };
        case 'installViaUniversalLink':
          return {'status': 'launched', 'handlerVerified': true};
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('shows parsed links and compatibility diagnostics', (tester) async {
    await tester.pumpWidget(const UnifiedEsimExampleApp());

    // The sample activation code is parsed on start-up.
    expect(find.textContaining('esimsetup.apple.com'), findsOneWidget);
    expect(find.textContaining('SM-DP+: smdp.example.com'), findsOneWidget);

    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SUPPORTED'), findsOneWidget);
    expect(find.textContaining('confidence: confirmed'), findsOneWidget);
  }, variant: android);

  testWidgets('invalid activation codes are explained', (tester) async {
    await tester.pumpWidget(const UnifiedEsimExampleApp());
    await tester.enterText(find.byType(TextField).first, r'LPA:1$https://x.com$A');
    await tester.pump();
    expect(find.textContaining('invalidSmdpAddress'), findsOneWidget);
  }, variant: android);

  testWidgets('universal-link install reports a launched flow', (tester) async {
    await tester.pumpWidget(const UnifiedEsimExampleApp());
    // ListView builds lazily: scroll the install card into existence.
    await tester.scrollUntilVisible(
      find.text('Universal Link'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Universal Link'));
    await tester.pumpAndSettle();
    expect(find.textContaining('OS flow launched (handler verified: true)'),
        findsOneWidget);
  }, variant: android);
}
