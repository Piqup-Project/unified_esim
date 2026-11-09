import 'package:flutter_test/flutter_test.dart';
import 'package:unified_esim/unified_esim.dart';

Matcher throwsIssue(LpaValidationIssue issue) => throwsA(
      isA<LpaFormatException>().having((e) => e.issue, 'issue', issue),
    );

void main() {
  group('LpaActivationCode.parse – valid input', () {
    test('parses the minimal SGP.22 form', () {
      final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC-123');
      expect(code.smdpAddress, 'smdp.example.com');
      expect(code.matchingId, 'ABC-123');
      expect(code.oid, isNull);
      expect(code.confirmationCodeRequired, isFalse);
      expect(code.warnings, isEmpty);
      expect(code.activationCode, r'LPA:1$smdp.example.com$ABC-123');
      expect(code.encodedActivationCode, r'1$smdp.example.com$ABC-123');
    });

    test('parses OID and confirmation-code-required flag', () {
      final code = LpaActivationCode.parse(
        r'LPA:1$SMDP.GSMA.COM$04386-AGYFT-A74Y8-3F815$1.3.6.1.4.1.31746$1',
      );
      expect(code.smdpAddress, 'smdp.gsma.com');
      expect(code.warnings, contains(LpaParseWarning.smdpAddressLowercased));
      expect(code.oid, '1.3.6.1.4.1.31746');
      expect(code.confirmationCodeRequired, isTrue);
      expect(
        code.activationCode,
        r'LPA:1$smdp.gsma.com$04386-AGYFT-A74Y8-3F815$1.3.6.1.4.1.31746$1',
      );
    });

    test('keeps the confirmation flag when the OID is empty', () {
      final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC$$1');
      expect(code.oid, isNull);
      expect(code.confirmationCodeRequired, isTrue);
      expect(code.activationCode, r'LPA:1$smdp.example.com$ABC$$1');
    });

    test('drops trailing empty optional fields and a "0" flag', () {
      final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC$$0');
      expect(code.confirmationCodeRequired, isFalse);
      expect(code.activationCode, r'LPA:1$smdp.example.com$ABC');
    });

    test('preserves a sixth field for round-tripping', () {
      final code = LpaActivationCode.parse(
        r'LPA:1$smdp.example.com$ABC$1.2.3$1$A1B2C3',
      );
      expect(code.extraFields, ['A1B2C3']);
      expect(code.activationCode, r'LPA:1$smdp.example.com$ABC$1.2.3$1$A1B2C3');
    });

    test('trims whitespace around the code and fields', () {
      final code =
          LpaActivationCode.parse('  LPA:1\$ smdp.example.com \$ ABC \t');
      expect(code.smdpAddress, 'smdp.example.com');
      expect(code.matchingId, 'ABC');
    });

    test('accepts a lower-case lpa: prefix with a warning', () {
      final code = LpaActivationCode.parse(r'lpa:1$smdp.example.com$ABC');
      expect(code.warnings, contains(LpaParseWarning.lowercasePrefix));
      expect(code.activationCode, r'LPA:1$smdp.example.com$ABC');
    });

    test('accepts a missing prefix unless requirePrefix is set', () {
      final code = LpaActivationCode.parse(r'1$smdp.example.com$ABC');
      expect(code.warnings, contains(LpaParseWarning.prefixAdded));
      expect(
        () => LpaActivationCode.parse(
          r'1$smdp.example.com$ABC',
          requirePrefix: true,
        ),
        throwsIssue(LpaValidationIssue.missingPrefix),
      );
    });

    test('accepts a trailing dot in the FQDN and strips it', () {
      final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com.$ABC');
      expect(code.smdpAddress, 'smdp.example.com');
    });

    test('extracts the code from an Apple Universal Link', () {
      final code = LpaActivationCode.parse(
        r'https://esimsetup.apple.com/esim_qrcode_provisioning?carddata=LPA:1$smdp.example.com$ABC',
      );
      expect(code.warnings, contains(LpaParseWarning.extractedFromUrl));
      expect(code.matchingId, 'ABC');
    });

    test('extracts a percent-encoded code from an Android link', () {
      final code = LpaActivationCode.parse(
        'https://esimsetup.android.com/esim_qrcode_provisioning'
        '?foo=bar&carddata=LPA%3A1%24smdp.example.com%24A%2BB',
      );
      expect(code.smdpAddress, 'smdp.example.com');
      // "+" must survive: it is not form-encoding for a space here.
      expect(code.matchingId, 'A+B');
    });

    test('non-SGP.22 matching-ID characters warn, strict mode rejects', () {
      final lenient = LpaActivationCode.parse(r'LPA:1$smdp.example.com$abc_123');
      expect(
        lenient.warnings,
        contains(LpaParseWarning.nonStandardMatchingIdCharacters),
      );
      expect(
        () => LpaActivationCode.parse(
          r'LPA:1$smdp.example.com$abc_123',
          strict: true,
        ),
        throwsIssue(LpaValidationIssue.invalidMatchingId),
      );
    });

    test('allows an empty matching ID only when asked', () {
      expect(
        () => LpaActivationCode.parse(r'LPA:1$smdp.example.com$'),
        throwsIssue(LpaValidationIssue.invalidMatchingId),
      );
      expect(
        () => LpaActivationCode.parse(r'LPA:1$smdp.example.com'),
        throwsIssue(LpaValidationIssue.invalidMatchingId),
      );
      final code = LpaActivationCode.parse(
        r'LPA:1$smdp.example.com$',
        allowEmptyMatchingId: true,
      );
      expect(code.matchingId, isEmpty);
      expect(code.warnings, contains(LpaParseWarning.emptyMatchingId));
    });
  });

  group('LpaActivationCode.parse – rejected input', () {
    final cases = <String, LpaValidationIssue>{
      '': LpaValidationIssue.empty,
      '   ': LpaValidationIssue.empty,
      'LPA:1\$smdp.example.com\$ABC\nLPA:1\$x.com\$Y':
          LpaValidationIssue.invalidCharacters,
      r'LPA:2$smdp.example.com$ABC': LpaValidationIssue.unsupportedFormat,
      r'LPA:$smdp.example.com$ABC': LpaValidationIssue.unsupportedFormat,
      'LPA:1': LpaValidationIssue.missingSmdpAddress,
      r'LPA:1$$ABC': LpaValidationIssue.missingSmdpAddress,
      r'LPA:1$https://smdp.example.com$ABC':
          LpaValidationIssue.invalidSmdpAddress,
      r'LPA:1$smdp.example.com:8443$ABC': LpaValidationIssue.invalidSmdpAddress,
      r'LPA:1$localhost$ABC': LpaValidationIssue.invalidSmdpAddress,
      r'LPA:1$-bad.example.com$ABC': LpaValidationIssue.invalidSmdpAddress,
      r'LPA:1$bad_host.example.com$ABC': LpaValidationIssue.invalidSmdpAddress,
      r'LPA:1$smdp.example.com$AB C': LpaValidationIssue.invalidMatchingId,
      r'LPA:1$smdp.example.com$ABÇ': LpaValidationIssue.invalidMatchingId,
      r'LPA:1$smdp.example.com$ABC$not-an-oid':
          LpaValidationIssue.invalidOid,
      r'LPA:1$smdp.example.com$ABC$1.02': LpaValidationIssue.invalidOid,
      r'LPA:1$smdp.example.com$ABC$$2':
          LpaValidationIssue.invalidConfirmationCodeFlag,
      r'LPA:1$smdp.example.com$ABC$$1$x$y': LpaValidationIssue.tooManyFields,
      'https://esimsetup.apple.com/esim_qrcode_provisioning?foo=1':
          LpaValidationIssue.missingCarddata,
    };
    cases.forEach((input, issue) {
      test('"$input" → ${issue.name}', () {
        expect(() => LpaActivationCode.parse(input), throwsIssue(issue));
        expect(LpaActivationCode.tryParse(input), isNull);
      });
    });

    test('LpaFormatException is a FormatException', () {
      expect(
        () => LpaActivationCode.parse('LPA:9'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('LpaActivationCode.fromParts', () {
    test('validates like parse', () {
      final code = LpaActivationCode.fromParts(
        smdpAddress: ' SMDP.Example.com ',
        matchingId: 'ABC-1',
        oid: '1.3.6',
        confirmationCodeRequired: true,
      );
      expect(code.activationCode, r'LPA:1$smdp.example.com$ABC-1$1.3.6$1');
      expect(
        () => LpaActivationCode.fromParts(
          smdpAddress: 'smdp.example.com',
          matchingId: r'A$B',
        ),
        throwsIssue(LpaValidationIssue.invalidMatchingId),
      );
      expect(
        () => LpaActivationCode.fromParts(smdpAddress: '', matchingId: 'A'),
        throwsIssue(LpaValidationIssue.missingSmdpAddress),
      );
    });

    test('equality is by canonical activation code', () {
      expect(
        LpaActivationCode.fromParts(
          smdpAddress: 'smdp.example.com',
          matchingId: 'ABC',
        ),
        LpaActivationCode.parse(r'lpa:1$SMDP.example.com$ABC'),
      );
    });

    test('toString masks the matching ID', () {
      final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$SECRET-123');
      expect(code.toString(), isNot(contains('SECRET-123')));
      expect(code.toString(), contains('smdp.example.com'));
    });
  });

  group('provisioning links', () {
    final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC-123');

    test('Apple link keeps the documented unencoded format', () {
      expect(
        code.appleUniversalLink().toString(),
        r'https://esimsetup.apple.com/esim_qrcode_provisioning?carddata=LPA:1$smdp.example.com$ABC-123',
      );
    });

    test('Android link uses the esimsetup.android.com host', () {
      final link = code.androidUniversalLink();
      expect(link.host, 'esimsetup.android.com');
      expect(link.path, '/esim_qrcode_provisioning');
      expect(
        link.toString(),
        endsWith(r'carddata=LPA:1$smdp.example.com$ABC-123'),
      );
    });

    test('strict encoding percent-encodes ":" and "\$"', () {
      expect(
        code.appleUniversalLink(encoding: LpaLinkEncoding.strict).toString(),
        'https://esimsetup.apple.com/esim_qrcode_provisioning'
        '?carddata=LPA%3A1%24smdp.example.com%24ABC-123',
      );
    });

    test('query-breaking characters are always encoded', () {
      final tricky = LpaActivationCode.parse(r'LPA:1$smdp.example.com$A&B#C+D=E%F');
      final link = tricky.appleUniversalLink().toString();
      expect(link, endsWith(r'carddata=LPA:1$smdp.example.com$A%26B%23C%2BD%3DE%25F'));
      // Round trip: the link parses back to the same code.
      expect(LpaActivationCode.parse(link), tricky);
    });

    test('lpa: scheme URI for third-party LPAs', () {
      expect(code.lpaSchemeUri().toString(), r'lpa:1$smdp.example.com$ABC-123');
    });

    test('links round-trip through parse for both encodings', () {
      for (final encoding in LpaLinkEncoding.values) {
        expect(
          LpaActivationCode.parse(code.androidUniversalLink(encoding: encoding).toString()),
          code,
        );
      }
    });

    test('encodeComponent encodes UTF-8 bytes', () {
      expect(
        LpaActivationCode.encodeComponent('é', LpaLinkEncoding.documented),
        '%C3%A9',
      );
    });
  });
}
