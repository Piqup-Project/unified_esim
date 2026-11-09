import 'dart:async';

import 'package:flutter/material.dart';
import 'package:unified_esim/unified_esim.dart';

void main() => runApp(const UnifiedEsimExampleApp());

class UnifiedEsimExampleApp extends StatelessWidget {
  const UnifiedEsimExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'unified_esim',
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        home: const EsimDemoPage(),
      );
}

class EsimDemoPage extends StatefulWidget {
  const EsimDemoPage({super.key});

  @override
  State<EsimDemoPage> createState() => _EsimDemoPageState();
}

class _EsimDemoPageState extends State<EsimDemoPage> {
  final _esim = UnifiedEsim();
  final _codeController = TextEditingController(
    text: r'LPA:1$smdp.example.com$EXAMPLE-MATCHING-ID',
  );
  final _confirmationController = TextEditingController();
  final _log = <String>[];
  late final StreamSubscription<EsimInstallProgress> _progressSubscription;

  IosCheckMode _iosMode = IosCheckMode.hardwareRegistry;
  String _compatibility = 'Not checked yet.';
  String _parse = '';
  String _metadata = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _progressSubscription = _esim.installProgress.listen(
      (event) => setState(() => _log.insert(0, event.toString())),
    );
    _parseCode();
  }

  @override
  void dispose() {
    _progressSubscription.cancel();
    _esim.dispose();
    _codeController.dispose();
    _confirmationController.dispose();
    super.dispose();
  }

  // --- Compatibility -------------------------------------------------------

  Future<void> _checkCompatibility() async {
    final result = await _esim.checkCompatibility(
      ios: IosCompatibilityOptions(mode: _iosMode),
    );
    final status = result.status;
    final verdict = switch (result) {
      EsimSupported() => 'SUPPORTED',
      EsimUnsupported(:final reason) => 'UNSUPPORTED (${reason.name})',
      EsimSupportUnknown(:final message) => 'UNKNOWN: $message',
    };
    final details = <String>[
      verdict,
      'confidence: ${status.confidence.name}',
      'os: ${status.osVersion} (supported: ${status.isOsSupported})',
      'hardware: ${status.isHardwareSupported}, eUICC enabled: ${status.isEuiccEnabled}',
      'simulator: ${status.isSimulator}',
      if (status.warnings.isNotEmpty)
        'warnings: ${status.warnings.map((w) => w.name).join(', ')}',
      if (status.android case final a?) ...[
        'API ${a.sdkInt}, FEATURE_TELEPHONY_EUICC: ${a.hasEuiccFeature}',
        'EuiccManager: ${a.euiccManagerAvailable}, eUICC OS: ${a.euiccOsVersion}',
        'carrier privileges: ${a.hasCarrierPrivileges}',
        'START_EUICC_ACTIVATION resolvable: ${a.canStartEuiccActivation}',
      ],
      if (status.ios case final i?) ...[
        'model: ${i.effectiveModelIdentifier} (${i.device.name ?? 'unnamed'}, '
            '${i.device.isKnown ? 'known' : 'inferred'})',
        'region: ${i.regionCode}, Universal Link: ${i.universalLinkSupported}',
        if (i.coreTelephonyQueried)
          'supportsCellularPlan: ${i.supportsCellularPlan}, '
              'supportsEmbeddedSIM: ${i.supportsEmbeddedSim}',
      ],
    ];
    setState(() => _compatibility = details.join('\n'));
  }

  // --- LPA parsing ----------------------------------------------------------

  LpaActivationCode? _parsedCode;

  void _parseCode() {
    try {
      final code = LpaActivationCode.parse(_codeController.text);
      _parsedCode = code;
      _parse = [
        'SM-DP+: ${code.smdpAddress}',
        'matching ID: ${code.matchingId}',
        'OID: ${code.oid ?? '—'}',
        'confirmation code required: ${code.confirmationCodeRequired}',
        if (code.warnings.isNotEmpty)
          'warnings: ${code.warnings.map((w) => w.name).join(', ')}',
        'Apple: ${code.appleUniversalLink()}',
        'Android: ${code.androidUniversalLink()}',
        'Strict: ${code.appleUniversalLink(encoding: LpaLinkEncoding.strict)}',
        'lpa: ${code.lpaSchemeUri()}',
      ].join('\n');
    } on LpaFormatException catch (e) {
      _parsedCode = null;
      _parse = 'Invalid (${e.issue.name}): ${e.message}';
    }
    setState(() {});
  }

  // --- Installation ---------------------------------------------------------

  Future<void> _install(List<EsimInstallStrategy> strategies) async {
    final code = _parsedCode;
    if (code == null || _busy) return;
    setState(() {
      _busy = true;
      _log.insert(0, '— install with ${strategies.map((s) => s.name).join(' → ')}');
    });
    final confirmation = _confirmationController.text.trim();
    final result = await _esim.install(
      code,
      options: EsimInstallOptions(
        strategies: strategies,
        confirmationCode: confirmation.isEmpty ? null : confirmation,
        copyActivationCodeForManualEntry: true,
      ),
    );
    final summary = switch (result) {
      EsimInstallSucceeded() => 'Installed.',
      EsimInstallLaunched(:final handlerVerified) =>
        'OS flow launched (handler verified: $handlerVerified). '
            'The OS shows the outcome.',
      EsimInstallNeedsVerification() =>
        'Flow ended ambiguously; check Settings → SIMs / Cellular.',
      EsimInstallCancelled() => 'Cancelled by the user.',
      EsimInstallFailed(:final code, :final message) =>
        'Failed: ${code.name} — $message',
    };
    if (!mounted) return;
    setState(() {
      _busy = false;
      _log.insert(0, 'RESULT: $summary  attempts: ${result.attempts}');
    });
  }

  // --- Metadata & settings --------------------------------------------------

  Future<void> _loadMetadata() async {
    try {
      final m = await _esim.getDeviceMetadata();
      setState(() => _metadata = [
            'EID: ${m.eid ?? 'unavailable (${m.eidUnavailableReason?.name})'}',
            'eUICC OS: ${m.euiccOsVersion}',
            'carrier privileges: ${m.hasCarrierPrivileges}',
            'modems: ${m.activeModemCount}',
            'SIM operator: ${m.simOperatorName} (${m.simCountryIso})',
            'network: ${m.networkOperatorName} (${m.networkCountryIso})',
            'accessible subscriptions: ${m.accessibleSubscriptions.length}',
            if (m.radioAccessTechnologies.isNotEmpty)
              'radio: ${m.radioAccessTechnologies}',
          ].join('\n'));
    } on EsimException catch (e) {
      setState(() => _metadata = 'Error: $e');
    }
  }

  Future<void> _openSettings() async {
    final target = await _esim.openEsimSettings();
    setState(() => _log.insert(0, 'Opened settings: ${target.name}'));
  }

  // --- UI -----------------------------------------------------------------

  Widget _section(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.all(8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _mono(String text) =>
      SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 12));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('unified_esim demo')),
        body: ListView(
          children: [
            _section('1. Compatibility diagnostics', [
              SegmentedButton<IosCheckMode>(
                segments: const [
                  ButtonSegment(value: IosCheckMode.hardwareRegistry, label: Text('Registry')),
                  ButtonSegment(value: IosCheckMode.combined, label: Text('Combined')),
                  ButtonSegment(value: IosCheckMode.coreTelephony, label: Text('CoreTelephony')),
                ],
                selected: {_iosMode},
                onSelectionChanged: (s) => setState(() => _iosMode = s.single),
              ),
              const Text('iOS mode (CoreTelephony needs the carrier entitlement)'),
              FilledButton(onPressed: _checkCompatibility, child: const Text('Check')),
              _mono(_compatibility),
            ]),
            _section('2. Activation code', [
              TextField(
                controller: _codeController,
                decoration: const InputDecoration(
                  labelText: r'LPA:1$smdp$matchingId, QR payload or provisioning URL',
                ),
                onChanged: (_) => _parseCode(),
              ),
              TextField(
                controller: _confirmationController,
                decoration: const InputDecoration(
                  labelText: 'Confirmation code (direct API only, optional)',
                ),
              ),
              _mono(_parse),
            ]),
            _section('3. Install', [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _install(const EsimInstallOptions().strategies),
                    child: const Text('Auto (link → system LPA)'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _install([EsimInstallStrategy.universalLink]),
                    child: const Text('Universal Link'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _install([EsimInstallStrategy.systemLpa]),
                    child: const Text('System LPA (Android)'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _install([EsimInstallStrategy.directApi]),
                    child: const Text('Direct API (carrier only)'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _mono(_log.take(30).join('\n')),
            ]),
            _section('4. Metadata & settings', [
              Wrap(spacing: 8, children: [
                OutlinedButton(onPressed: _loadMetadata, child: const Text('Read metadata')),
                OutlinedButton(onPressed: _openSettings, child: const Text('Open eSIM settings')),
              ]),
              _mono(_metadata),
            ]),
          ],
        ),
      );
}
