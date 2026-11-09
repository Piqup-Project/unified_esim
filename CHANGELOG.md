## 0.1.0

- Initial release.
- `UnifiedEsim.checkCompatibility`: Android (`FEATURE_TELEPHONY_EUICC`, null-safe `EuiccManager`, `isEnabled`) and iOS (registry Mode A, CoreTelephony Mode B, combined), with confidence levels and warnings.
- `LpaActivationCode`: SGP.22 parsing and validation; builds Apple, Android and `lpa:` links with documented or strict encoding.
- `UnifiedEsim.install`: Universal Link, system LPA and direct API strategies, with fallback, typed sealed results, a progress stream and timeouts.
- `UnifiedEsim.getDeviceMetadata` and `UnifiedEsim.openEsimSettings`.
