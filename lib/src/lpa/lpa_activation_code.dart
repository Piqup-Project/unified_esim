import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;

/// Why an activation code was rejected by [LpaActivationCode.parse].
enum LpaValidationIssue {
  /// The input was empty or whitespace only.
  empty,

  /// The input has more than one line or contains control characters.
  invalidCharacters,

  /// The `LPA:` prefix is missing and `requirePrefix` was set.
  missingPrefix,

  /// The AC_Format field is not `1`, the only format defined by GSMA SGP.22.
  unsupportedFormat,

  /// The SM-DP+ address field is missing or empty.
  missingSmdpAddress,

  /// The SM-DP+ address is not a bare fully-qualified domain name.
  invalidSmdpAddress,

  /// The matching ID (AC_Token) is missing, or contains forbidden characters.
  invalidMatchingId,

  /// The SM-DP+ OID is not a dotted-decimal object identifier.
  invalidOid,

  /// The confirmation-code-required flag is neither empty, `0` nor `1`.
  invalidConfirmationCodeFlag,

  /// More `$`-separated fields than SGP.22 defines.
  tooManyFields,

  /// A provisioning URL was supplied but its `carddata` parameter is missing.
  missingCarddata,
}

/// Non-fatal observations made while parsing an activation code.
enum LpaParseWarning {
  /// The prefix was lower-case `lpa:` (accepted, normalized to `LPA:`).
  lowercasePrefix,

  /// No `LPA:` prefix was present (accepted because `requirePrefix` is false).
  prefixAdded,

  /// The input was a provisioning URL; the activation code was extracted.
  extractedFromUrl,

  /// The matching ID uses characters outside SGP.22's `[0-9A-Z-]` set.
  /// Many real codes do this, so it is only a warning unless `strict` is set.
  nonStandardMatchingIdCharacters,

  /// The matching ID is empty (allowed only with `allowEmptyMatchingId`).
  emptyMatchingId,

  /// The SM-DP+ address contained upper-case letters; it was lower-cased.
  smdpAddressLowercased,
}

/// Thrown by [LpaActivationCode.parse] and [LpaActivationCode.fromParts].
class LpaFormatException implements FormatException {
  /// Creates an exception for [issue].
  const LpaFormatException(this.issue, this.message, [this.source]);

  /// The validation rule that failed.
  final LpaValidationIssue issue;

  @override
  final String message;

  @override
  final String? source;

  @override
  int? get offset => null;

  @override
  String toString() => 'LpaFormatException(${issue.name}): $message';
}

/// How characters are percent-encoded when building provisioning links.
enum LpaLinkEncoding {
  /// Keeps `:` and `$` literal, as in Apple's and providers' documented
  /// `carddata=LPA:1$smdp$id` examples, and percent-encodes every other
  /// character that is not RFC 3986 unreserved (`A-Z a-z 0-9 - . _ ~`).
  documented,

  /// Percent-encodes everything except RFC 3986 unreserved characters, so
  /// `:` becomes `%3A` and `$` becomes `%24`.
  strict,
}

/// A parsed, validated GSMA SGP.22 activation code.
///
/// Format:
///
/// ```text
/// LPA:1$<SM-DP+ address>$<matching ID>[$<SM-DP+ OID>[$<confirmation flag>[$<extra>…]]]
/// ```
@immutable
final class LpaActivationCode {
  const LpaActivationCode._({
    required this.smdpAddress,
    required this.matchingId,
    this.oid,
    this.confirmationCodeRequired = false,
    this.extraFields = const [],
    this.warnings = const {},
  });

  /// Builds a code from separate fields, validating each one exactly as
  /// [parse] would.
  ///
  /// Throws [LpaFormatException] on invalid input.
  factory LpaActivationCode.fromParts({
    required String smdpAddress,
    required String matchingId,
    String? oid,
    bool confirmationCodeRequired = false,
    bool strict = false,
    bool allowEmptyMatchingId = false,
  }) {
    final warnings = <LpaParseWarning>{};
    final smdp = _validateSmdp(smdpAddress.trim(), warnings);
    final id = _validateMatchingId(
      matchingId.trim(),
      warnings,
      strict: strict,
      allowEmpty: allowEmptyMatchingId,
    );
    final normalizedOid = _validateOid(oid?.trim() ?? '');
    return LpaActivationCode._(
      smdpAddress: smdp,
      matchingId: id,
      oid: normalizedOid,
      confirmationCodeRequired: confirmationCodeRequired,
      warnings: Set.unmodifiable(warnings),
    );
  }

  /// Parses a raw activation code, a QR-code payload, or an Apple/Android
  /// provisioning URL that carries the code in its `carddata` parameter.
  ///
  /// - Surrounding whitespace is trimmed; a lower-case `lpa:` prefix is
  ///   accepted.
  /// - With [requirePrefix] false (the default), `1$smdp$id` without the
  ///   `LPA:` prefix is accepted and a warning is recorded.
  /// - With [strict] true, the matching ID must match SGP.22's `[0-9A-Z-]`.
  /// - An empty matching ID is rejected unless [allowEmptyMatchingId] is set.
  ///
  /// Throws [LpaFormatException] on invalid input.
  factory LpaActivationCode.parse(
    String input, {
    bool requirePrefix = false,
    bool strict = false,
    bool allowEmptyMatchingId = false,
  }) {
    final warnings = <LpaParseWarning>{};
    var raw = input.trim();
    if (raw.isEmpty) {
      throw const LpaFormatException(
        LpaValidationIssue.empty,
        'The activation code is empty.',
      );
    }
    if (raw.contains(RegExp(r'[\x00-\x1F\x7F]'))) {
      throw LpaFormatException(
        LpaValidationIssue.invalidCharacters,
        'The activation code contains line breaks or control characters.',
        input,
      );
    }

    final lower = raw.toLowerCase();
    if (lower.startsWith('https://') || lower.startsWith('http://')) {
      raw = _extractCarddata(raw, input);
      warnings.add(LpaParseWarning.extractedFromUrl);
    }

    if (raw.startsWith('LPA:')) {
      raw = raw.substring(4);
    } else if (raw.toLowerCase().startsWith('lpa:')) {
      raw = raw.substring(4);
      warnings.add(LpaParseWarning.lowercasePrefix);
    } else if (requirePrefix) {
      throw LpaFormatException(
        LpaValidationIssue.missingPrefix,
        'The activation code must start with "LPA:".',
        input,
      );
    } else {
      warnings.add(LpaParseWarning.prefixAdded);
    }

    final fields = raw.split(r'$');
    if (fields.first != '1') {
      throw LpaFormatException(
        LpaValidationIssue.unsupportedFormat,
        'Unsupported activation code format "${fields.first}"; '
        'GSMA SGP.22 defines only format "1".',
        input,
      );
    }
    if (fields.length < 2 || fields[1].trim().isEmpty) {
      throw LpaFormatException(
        LpaValidationIssue.missingSmdpAddress,
        'The SM-DP+ address is missing.',
        input,
      );
    }
    if (fields.length < 3) {
      if (!allowEmptyMatchingId) {
        throw LpaFormatException(
          LpaValidationIssue.invalidMatchingId,
          'The matching ID is missing.',
          input,
        );
      }
    }
    if (fields.length > 6) {
      throw LpaFormatException(
        LpaValidationIssue.tooManyFields,
        'The activation code has ${fields.length} fields; at most 6 are '
        'defined by GSMA SGP.22.',
        input,
      );
    }

    final smdp = _validateSmdp(fields[1].trim(), warnings);
    final id = _validateMatchingId(
      fields.length > 2 ? fields[2].trim() : '',
      warnings,
      strict: strict,
      allowEmpty: allowEmptyMatchingId,
    );
    final oid = _validateOid(fields.length > 3 ? fields[3].trim() : '');
    final flagField = fields.length > 4 ? fields[4].trim() : '';
    final bool confirmationRequired;
    switch (flagField) {
      case '' || '0':
        confirmationRequired = false;
      case '1':
        confirmationRequired = true;
      default:
        throw LpaFormatException(
          LpaValidationIssue.invalidConfirmationCodeFlag,
          'The confirmation-code-required flag must be empty, "0" or "1", '
          'not "$flagField".',
          input,
        );
    }
    final extra = fields.length > 5
        ? List<String>.unmodifiable(fields.sublist(5).map((f) => f.trim()))
        : const <String>[];

    return LpaActivationCode._(
      smdpAddress: smdp,
      matchingId: id,
      oid: oid,
      confirmationCodeRequired: confirmationRequired,
      extraFields: extra,
      warnings: Set.unmodifiable(warnings),
    );
  }

  /// Like [parse], but returns `null` instead of throwing.
  static LpaActivationCode? tryParse(
    String input, {
    bool requirePrefix = false,
    bool strict = false,
    bool allowEmptyMatchingId = false,
  }) {
    try {
      return LpaActivationCode.parse(
        input,
        requirePrefix: requirePrefix,
        strict: strict,
        allowEmptyMatchingId: allowEmptyMatchingId,
      );
    } on LpaFormatException {
      return null;
    }
  }

  /// The SM-DP+ server address, a bare lower-case FQDN.
  final String smdpAddress;

  /// The matching ID (SGP.22 "AC_Token"). May be empty only when parsed with
  /// `allowEmptyMatchingId`.
  final String matchingId;

  /// The optional SM-DP+ object identifier (dotted decimal).
  final String? oid;

  /// Whether the user must enter a confirmation code during installation.
  final bool confirmationCodeRequired;

  /// Any fields after the confirmation flag (e.g. the SGP.22 v2.2 eSIM CA
  /// RootCA public key identifier), preserved for round-tripping.
  final List<String> extraFields;

  /// Non-fatal observations made while parsing.
  final Set<LpaParseWarning> warnings;

  /// The canonical activation code, e.g. `LPA:1$smdp.example.com$ABC-123`.
  ///
  /// Trailing empty optional fields are omitted.
  String get activationCode {
    final fields = <String>['1', smdpAddress, matchingId];
    final optional = <String>[
      oid ?? '',
      confirmationCodeRequired ? '1' : '',
      ...extraFields,
    ];
    var last = optional.length - 1;
    while (last >= 0 && optional[last].isEmpty) {
      last--;
    }
    fields.addAll(optional.take(last + 1));
    return 'LPA:${fields.join(r'$')}';
  }

  /// The SGP.22 activation code without the `LPA:` QR-code scheme prefix, e.g.
  /// `1$smdp.example.com$ABC-123`. This is the form Android's
  /// `DownloadableSubscription` documents for its encoded activation code.
  String get encodedActivationCode =>
      activationCode.substring('LPA:'.length);

  /// Apple's Universal Link (iOS 17.4+):
  /// `https://esimsetup.apple.com/esim_qrcode_provisioning?carddata=…`.
  Uri appleUniversalLink({
    LpaLinkEncoding encoding = LpaLinkEncoding.documented,
  }) =>
      _provisioningLink('esimsetup.apple.com', encoding);

  /// The Android provisioning link handled by Google's system eSIM installer
  /// (reported to need Google Play services 25.14.34+):
  /// `https://esimsetup.android.com/esim_qrcode_provisioning?carddata=…`.
  Uri androidUniversalLink({
    LpaLinkEncoding encoding = LpaLinkEncoding.documented,
  }) =>
      _provisioningLink('esimsetup.android.com', encoding);

  /// A lower-case `lpa:` URI understood by third-party LPAs such as
  /// OpenEUICC, e.g. `lpa:1$smdp.example.com$ABC`.
  Uri lpaSchemeUri({LpaLinkEncoding encoding = LpaLinkEncoding.documented}) {
    final body = activationCode.substring('LPA:'.length);
    return Uri.parse('lpa:${encodeComponent(body, encoding)}');
  }

  Uri _provisioningLink(String host, LpaLinkEncoding encoding) => Uri.parse(
        'https://$host/esim_qrcode_provisioning'
        '?carddata=${encodeComponent(activationCode, encoding)}',
      );

  /// Percent-encodes [value] for a URL query component using [encoding].
  @visibleForTesting
  static String encodeComponent(String value, LpaLinkEncoding encoding) {
    final buffer = StringBuffer();
    for (final byte in utf8.encode(value)) {
      final char = String.fromCharCode(byte);
      final unreserved = (byte >= 0x30 && byte <= 0x39) || // 0-9
          (byte >= 0x41 && byte <= 0x5A) || // A-Z
          (byte >= 0x61 && byte <= 0x7A) || // a-z
          char == '-' ||
          char == '.' ||
          char == '_' ||
          char == '~';
      final keep = unreserved ||
          (encoding == LpaLinkEncoding.documented &&
              (char == r'$' || char == ':'));
      if (keep) {
        buffer.write(char);
      } else {
        buffer
          ..write('%')
          ..write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return buffer.toString();
  }

  static String _extractCarddata(String url, String input) {
    final Uri uri;
    try {
      uri = Uri.parse(url);
    } on FormatException {
      throw LpaFormatException(
        LpaValidationIssue.missingCarddata,
        'The provisioning URL is not a valid URL.',
        input,
      );
    }
    // Uri.queryParameters decodes '+' as a space, which would corrupt codes;
    // decode the raw query manually instead.
    for (final pair in uri.query.split('&')) {
      final separator = pair.indexOf('=');
      if (separator <= 0) continue;
      if (pair.substring(0, separator) == 'carddata') {
        final value = Uri.decodeComponent(pair.substring(separator + 1));
        if (value.trim().isNotEmpty) return value.trim();
      }
    }
    throw LpaFormatException(
      LpaValidationIssue.missingCarddata,
      'The provisioning URL has no "carddata" parameter.',
      input,
    );
  }

  static final RegExp _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

  static String _validateSmdp(String value, Set<LpaParseWarning> warnings) {
    if (value.isEmpty) {
      throw const LpaFormatException(
        LpaValidationIssue.missingSmdpAddress,
        'The SM-DP+ address is missing.',
      );
    }
    if (value.contains('://') || value.contains('/') || value.contains(':')) {
      throw LpaFormatException(
        LpaValidationIssue.invalidSmdpAddress,
        'The SM-DP+ address must be a bare domain name without scheme, port '
        'or path (got "$value").',
        value,
      );
    }
    final lower = value.toLowerCase();
    if (lower != value) warnings.add(LpaParseWarning.smdpAddressLowercased);
    final labels = lower.endsWith('.')
        ? lower.substring(0, lower.length - 1).split('.')
        : lower.split('.');
    if (lower.length > 253 ||
        labels.length < 2 ||
        !labels.every(_label.hasMatch)) {
      throw LpaFormatException(
        LpaValidationIssue.invalidSmdpAddress,
        '"$value" is not a valid fully-qualified domain name.',
        value,
      );
    }
    return labels.join('.');
  }

  static final RegExp _sgp22MatchingId = RegExp(r'^[0-9A-Z-]+$');
  static final RegExp _printableAscii = RegExp(r'^[\x21-\x7E]+$');

  static String _validateMatchingId(
    String value,
    Set<LpaParseWarning> warnings, {
    required bool strict,
    required bool allowEmpty,
  }) {
    if (value.isEmpty) {
      if (!allowEmpty) {
        throw const LpaFormatException(
          LpaValidationIssue.invalidMatchingId,
          'The matching ID is empty.',
        );
      }
      warnings.add(LpaParseWarning.emptyMatchingId);
      return value;
    }
    if (value.contains(r'$') || !_printableAscii.hasMatch(value)) {
      throw LpaFormatException(
        LpaValidationIssue.invalidMatchingId,
        'The matching ID may only contain printable ASCII characters other '
        r'than "$" and spaces.',
        value,
      );
    }
    if (!_sgp22MatchingId.hasMatch(value)) {
      if (strict) {
        throw LpaFormatException(
          LpaValidationIssue.invalidMatchingId,
          'Strict mode: the matching ID must contain only 0-9, A-Z and "-".',
          value,
        );
      }
      warnings.add(LpaParseWarning.nonStandardMatchingIdCharacters);
    }
    return value;
  }

  static final RegExp _oid = RegExp(r'^[0-2](\.(0|[1-9][0-9]*))+$');

  static String? _validateOid(String value) {
    if (value.isEmpty) return null;
    if (!_oid.hasMatch(value)) {
      throw LpaFormatException(
        LpaValidationIssue.invalidOid,
        '"$value" is not a dotted-decimal object identifier.',
        value,
      );
    }
    return value;
  }

  @override
  bool operator ==(Object other) =>
      other is LpaActivationCode && other.activationCode == activationCode;

  @override
  int get hashCode => activationCode.hashCode;

  /// Masks the matching ID so codes can be logged safely.
  @override
  String toString() {
    final masked = matchingId.length <= 4
        ? '****'
        : '${matchingId.substring(0, 2)}…${matchingId.substring(matchingId.length - 2)}';
    return 'LpaActivationCode($smdpAddress, $masked'
        '${confirmationCodeRequired ? ', confirmation required' : ''})';
  }
}
