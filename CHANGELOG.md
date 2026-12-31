## 0.1.1

- Fix the Android build ([#1](https://github.com/Piqup-Project/unified_esim/issues/1)). The direct-API code called `DownloadableSubscription.setConfirmationCode`, a hidden framework method that is not in the public SDK, so every app that depended on the plugin failed at `:unified_esim:compileDebugKotlin`.
- On Android 9–11 the direct API no longer sends `EsimInstallOptions.confirmationCode`. The public SDK cannot attach one before Android 12; Android asks the user for it during the download.
- Add a CI workflow that analyzes, tests and builds the example APK.

## 0.1.0

- Initial release.
- `UnifiedEsim.checkCompatibility`: Android (`FEATURE_TELEPHONY_EUICC`, null-safe `EuiccManager`, `isEnabled`) and iOS (registry Mode A, CoreTelephony Mode B, combined), with confidence levels and warnings.
- `LpaActivationCode`: SGP.22 parsing and validation; builds Apple, Android and `lpa:` links with documented or strict encoding.
- `UnifiedEsim.install`: Universal Link, system LPA and direct API strategies, with fallback, typed sealed results, a progress stream and timeouts.
- `UnifiedEsim.getDeviceMetadata` and `UnifiedEsim.openEsimSettings`.
