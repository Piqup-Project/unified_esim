# unified_esim

eSIM compatibility diagnostics, GSMA SGP.22 activation-code parsing and multi-strategy eSIM profile installation for Flutter on **Android and iOS**.

It was built from a source audit of 10 existing pub.dev eSIM packages (see [`doc/AUDIT_REPORT.md`](doc/AUDIT_REPORT.md)). It keeps their useful ideas and fixes the bugs the audit found:

- launch crashes on Android 15+;
- hanging futures;
- iPads always reported unsupported;
- placeholder manifest permissions that block installs;
- "URL opened" reported as "installed".

## Capabilities

| | Android | iOS |
|---|---|---|
| **Compatibility check** | API ≥ 28 → `FEATURE_TELEPHONY_EUICC` → null-safe `EuiccManager` → `isEnabled()`, returned as confirmed diagnostics | **Mode A** (no entitlement): model registry, simulator / iOS-on-Mac detection, CN/HK/MO regional risk, app overrides. **Mode B** (entitled apps): `CTCellularPlanProvisioning.supportsCellularPlan()`. **Combined**: A, upgraded by B. |
| **Activation-code parsing** | `LpaActivationCode`: prefix variants, OID, confirmation flag, QR payloads, provisioning URLs, strict validation | same |
| **Strategy 1: OS provisioning link** (no entitlements) | `esimsetup.android.com` link launched with `FLAG_ACTIVITY_REQUIRE_NON_BROWSER` (Android 11+), so a browser hand-off is never reported as success | `esimsetup.apple.com` Universal Link, gated on iOS 17.4 |
| **Strategy 2: system LPA** | `ACTION_START_EUICC_ACTIVATION` (Android 11+). Falls back to the eSIM settings screen. `RESULT_CANCELED` is verified against subscription changes. | n/a (falls through) |
| **Strategy 3: direct API** (carrier only) | `downloadSubscription` with a scoped receiver, consent resolution, timeout and typed error mapping | `addPlan` with separate SM-DP+ / matching-ID fields and full result mapping |
| **Metadata** | EID (carrier privileges), eUICC OS version, carrier privileges, modem count, SIM/network operator, carrier-privileged subscriptions | radio access technology per service |
| **Settings shortcut** | eSIM list → network-operator → wireless → system settings | app's Settings page (the only public option) |

## Quick start

```dart
final esim = UnifiedEsim();

// 1. Can this device use eSIM?
final compat = await esim.checkCompatibility();
switch (compat) {
  case EsimSupported(:final status):
    print('supported (${status.confidence.name}) ${status.warnings}');
  case EsimUnsupported(:final reason):
    print('unsupported: ${reason.name}');
  case EsimSupportUnknown(:final message):
    print('unknown: $message');
}

// 2. Parse whatever the user scanned or pasted.
final code = LpaActivationCode.parse(r'LPA:1$smdp.example.com$ABC-123');

// 3. Install: OS provisioning link first, then the Android system LPA.
final result = await esim.install(code);
switch (result) {
  case EsimInstallSucceeded():
    // confirmed by the platform
  case EsimInstallLaunched():
    // OS flow opened; the OS shows the outcome
  case EsimInstallNeedsVerification():
    // ambiguous system result; ask the user to check Settings
  case EsimInstallCancelled():
  case EsimInstallFailed(:final code, :final message):
    print('${code.name}: $message  attempts: ${result.attempts}');
}
```

Follow progress with `esim.installProgress`. It reports attempt start and finish, native stages such as `resolutionStarted`, and completion.

## Choosing strategies

`EsimInstallOptions.strategies` is an ordered list. A strategy that **cannot run here** falls back to the next one. That covers unsupported OS version, no handler, missing carrier privilege or entitlement, and a missing confirmation code for the direct API. User cancellation, invalid codes and network errors are returned immediately. Tune this with `fallbackOn`.

| App type | Recommended order |
|---|---|
| Travel / reseller eSIM app (no carrier privileges, no Apple entitlement) | **default**: `[universalLink, systemLpa]` |
| Carrier / MVNO app with carrier privileges and the Apple entitlement | `[directApi, universalLink, systemLpa]` |

Why the direct API is opt-in:

- **Android:** `downloadSubscription` requires the app to be "authorized to manage … the subscription to be downloaded according to the subscription metadata". The consent resolution only covers the *currently active* subscription.
- **iOS:** `CTCellularPlanProvisioning` is "only available to carrier apps with the `com.apple.CommCenter.fine-grained` entitlement" with the value `public-cellular-plan`.

  The names `com.apple.developer.networking.carrier-plan` and `…cellular-provider` circulate online. Neither appears in Apple's documentation.

## Platform setup

**Android.** No permissions are required, and the library manifest only adds `<queries>` for the two system eSIM intents.

- If the host app already holds `READ_PHONE_STATE`, the system-LPA strategy also compares active subscription IDs before and after the flow. Otherwise it uses the permission-free `OnSubscriptionsChangedListener` only.
- Minimum API 24. eSIM features need API 28+, the system LPA intent API 30+, and the non-browser link check API 30+.

**iOS.** iOS 15+, CocoaPods or SwiftPM.

- The Universal Link needs iOS 17.4+.
- Mode B and the direct API need the entitlement above. Without it, Mode B returns `false` (reported as a warning, never as "unsupported" in combined mode), and the direct API reports `entitlementMissing`, which falls back.

## Limitations, stated plainly

- **iOS hardware detection is a registry, not an API.** Apple offers no reliable public check for non-carrier apps. New models are inferred: iPhones as capable with `low` confidence, unknown iPads as `unknown`. Extend with `IosCompatibilityOptions.includeModels` / `excludeModels` or a custom `IosEsimDeviceRegistry`.
- **Regional variants can't be detected.** Mainland China / HK / Macau dual-physical-SIM iPhones share identifiers with eSIM models, so the CN/HK/MO check uses the user's region setting and only lowers confidence.
- **The Android provisioning link is documented by eSIM providers, not by Google.** It reportedly needs Google Play services ≥ 25.14.34. On Android 11+ a missing handler falls back automatically; on Android 9–10 a launch is reported with `handlerVerified: false`.
- **`ACTION_START_EUICC_ACTIVATION` is documented as a carrier-app action.** The LPA may refuse other callers, in which case the eSIM settings screen opens instead.
- **The "subscription changed" signal is a hint, not proof.** That is why it yields `userFlowCompletedVerifyInSettings` rather than `installed`.
- **Confirmation codes on Android 9–11 come from the user, not the app.** The public SDK can attach `EsimInstallOptions.confirmationCode` to a direct download only from Android 12. On older versions the code is not sent, and Android asks the user for it during the download.

## Verification status

- **Dart (114 tests pass, `flutter analyze` clean):** parser, links, registry, evaluator, install engine, method channel and example widget tests. Run them with `flutter test` here and in `example/`.
- **Android:** `flutter build apk --debug` of `example/` succeeds against the public Android SDK (compileSdk 36, AGP 9.1.0, Kotlin 2.4.0), and the unit tests in `android/src/test` pass through Gradle. The CI workflow runs both. Android lint is not clean yet: it reports API-level errors for calls that are guarded at runtime in ways lint cannot follow. **Not yet run on a physical device.**
- **iOS Swift: not compiled.** It was written against documented APIs, but no Swift toolchain was available. **Build and test it in Xcode before shipping.**
