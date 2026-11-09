# eSIM Flutter Packages: Source Audit

Audit date: 2026-11-09. Toolchain baseline: Flutter 3.47.9 stable, which ships AGP 9.1.0, Kotlin 2.4.0, compileSdk/targetSdk 36, iOS 15 and SwiftPM on by default.

Sources were the latest pub.dev archives, fetched via `https://pub.dev/api/packages/<name>`; code-gap paths are relative to each package root.

**How findings were verified.** Every finding carries one or more tags:

| Tag | Meaning |
|---|---|
| **[Exec]** | Executed: the package's compiled Kotlin ran in a JVM harness against the AOSP Android 16 framework jar. |
| **[Kotlinc]** | Compiler output from Kotlin 2.4 against Android 16 framework classes and the Flutter 3.47.9 embedding jar. |
| **[Bytecode]** | AOSP or Flutter-engine bytecode inspected with `javap`. |
| **[Docs]** | Official Android or Apple reference documentation. |
| **[Read]** | Source review only. |

**What could not be done here:** testing on real devices, running AGP (Google Maven is blocked in this sandbox), building for iOS (Linux host), and reaching `esimsetup.*` hosts (blocked by the network policy).

---

## 0. Platform ground truth (verified before judging packages)

| # | Fact | Evidence |
|---|---|---|
| G1 | `EuiccManager.downloadSubscription` has exactly **one** public overload: `(DownloadableSubscription, boolean, PendingIntent)`. | [Docs] [Kotlinc] |
| G2 | `downloadSubscription` requires `WRITE_EMBEDDED_SUBSCRIPTIONS` (privileged), or that the caller is "authorized to manage both the currently-active subscription … **and the subscription to be downloaded according to the subscription metadata**". `EMBEDDED_SUBSCRIPTION_RESULT_RESOLVABLE_ERROR` only resolves the *currently active* half, by asking for user consent. A generic travel-eSIM app that isn't listed in the profile's access rules cannot download through this API. | [Docs] |
| G3 | `ACTION_START_EUICC_ACTIVATION` was added in API 30 and is documented as "sent by a **carrier app**"; "LPA needs to check if caller's package name is allowed". It returns `RESULT_OK` on success. `RESULT_CANCELED` means "treat as if the user pressed back". | [Docs] |
| G4 | **From Android 15, `getSystemService(EUICC_SERVICE)` can return `null`.** This happens when the device lacks `android.hardware.telephony.euicc`, the device launched on Android 15+ (vendor API ≥ 202404), and the app targets SDK ≥ 35 (compat change `ENABLE_CHECKING_TELEPHONY_FEATURES`, id 330583731). API 33 and 34 always return an instance. | [Bytecode] |
| G5 | `EuiccManager.getEid()` requires carrier privileges on the active subscription. `getEuiccInfo()` has no stated permission and may be `null`. `getAvailableMemoryInBytes()` needs API 35 plus `READ_PHONE_STATE` or carrier privileges. | [Docs] |
| G6 | `SubscriptionManager.addOnSubscriptionsChangedListener` needs **no permission**, and fires once immediately on registration. | [Docs] |
| G7 | `CTCellularPlanProvisioning` is "only available to carrier apps with the **`com.apple.CommCenter.fine-grained`** entitlement, where the entitlement's array of values includes `public-cellular-plan`". The entitlement is requested via a form. `supportsCellularPlan()` "returns whether the device **and your app** meet eSIM provisioning requirements", so it is `false` without the entitlement. | [Docs] |
| G8 | **Entitlement names in circulation that do not appear in Apple's docs:** `com.apple.developer.networking.carrier-plan` (Apple's docs URL returns 404) and `com.apple.developer.networking.cellular-provider` (cited by `esim_check`'s README). Use `com.apple.CommCenter.fine-grained`. | [Docs] |
| G9 | Apple Universal Link `https://esimsetup.apple.com/esim_qrcode_provisioning?carddata=LPA:1$…` works on iOS 17.4+. Below 17.4 it opens a web page. | [Docs]: provider docs only; no Apple developer page found |
| G10 | Android link `https://esimsetup.android.com/esim_qrcode_provisioning?carddata=LPA:1$…` reportedly needs Google Play services ≥ 25.14.34. | Third-party provider docs only; **no official Google page found** |
| G11 | **The "Android 14+ `ACTION_START_EUICC_ACTIVATION` returns `RESULT_CANCELED` after a successful install" claim could not be substantiated** as a version-specific regression. The closest public reports are a Samsung S20 firmware issue on Android 11 and an unresolved Stack Overflow thread. *None of the 10 packages uses this intent.* `unified_esim` still treats `RESULT_CANCELED` as ambiguous and verifies, because G3 makes the code's meaning user-dependent. | [Docs] + search |
| G12 | Flutter 3.47 hard-fails (`throwToolExit`) when a **SwiftPM-only** plugin is used in a CocoaPods project. It auto-applies `kotlin-android` to plugins when built-in Kotlin is off, which is the template default. It does **not** inject a missing Android `namespace`. | [Read] `flutter_tools` source |

---

## 1. Master comparison matrix

Legend: ✅ works, ⚠️ partial or conditional, ❌ absent or broken, 💥 crash or build break.

| | esim | esim_universal_installer | esim_installer_flutter | esim_manager | flutter_esim | esim_compatibility | flutter_esim_pro | esim_installer | esimchecker | esim_check |
|---|---|---|---|---|---|---|---|---|---|---|
| Version audited | 0.0.4 | 1.0.0 | 1.2.1 | 0.1.0 | 0.0.4 | 1.0.3 | 0.0.3 | 0.0.5 | 0.0.2 | 1.2.2+1 |
| Native code | Kotlin + Swift/ObjC | **none** (Dart only) | Kotlin + Swift | Kotlin + Swift | Kotlin + Swift | Kotlin/Java + Swift | Kotlin + Swift (fork of flutter_esim) | Kotlin + Swift | Kotlin + Swift | Kotlin + Swift (SPM) |
| Android check | ❌ channel mismatch | ✅ via esim_compatibility | ✅ `isEnabled` | ⚠️ `isEnabled`, API ≥ 29 only | ✅ `isEnabled` | ✅ `isEnabled` | ✅ `isEnabled` | ✅ `isEnabled` | ✅ `isEnabled` | ✅ `isEnabled` |
| `FEATURE_TELEPHONY_EUICC` check | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| iOS check | ⚠️ `supportsCellularPlan` only (false w/o entitlement) | ⚠️ inherits iPhone-only list | ⚠️ list **AND** `supportsCellularPlan` | ⚠️ wrong iPad list | ⚠️ stale list, override dropped | ❌ iPads always false | ⚠️ stale list | ❌ | ❌ | ✅ list + heuristic + overrides |
| Simulator handling | ❌ | ⚠️ via dep | ❌ | ❌ | ❌ | ✅ `SIMULATOR_MODEL_IDENTIFIER` | ❌ | ❌ | ❌ | ⚠️ returns false |
| Regional (CN/HK/MO) awareness | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ⚠️ README + exclude list |
| Android install | ❌ | ⚠️ Android link | ❌ `ACTION_VIEW` `LPA:` | ⚠️ Android link | ⚠️ `downloadSubscription` + resolution | ❌ | ⚠️ same as flutter_esim | 💥 does not compile | ❌ | ❌ |
| iOS install | ❌ | ✅ Apple link | ⚠️ Apple link, gated by `supportsCellularPlan` | ✅ Apple link | ⚠️ `addPlan` (entitlement) w/ malformed request | ❌ | ⚠️ same | ✅ Apple link | ❌ | ❌ |
| Install result signal | n/a | "launched" | none | `bool` (opened) + dead stream | EventChannel; Android method never returns | n/a | same | `bool` | n/a | n/a |
| Uses `ACTION_START_EUICC_ACTIVATION` | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| EID / EuiccInfo | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Profile list / active profile | ❌ | ❌ | ❌ | ⚠️ stubs only | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| LPA parsing / validation | ❌ | ⚠️ empty + `$` check, no confirmation-code flag | ❌ concatenation | ⚠️ adds `LPA:` prefix only | ❌ raw | ❌ | ❌ | ❌ | ❌ | ❌ |
| Typed errors | ❌ int codes | ✅ exception classes | ❌ | ❌ | ❌ string events | ❌ | ❌ | ❌ | ❌ | ❌ |
| Builds on Flutter 3.47 (Android) | 💥 no namespace | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 💥 6 compile errors | 💥 no namespace | ⚠️ needs Kotlin ≥ 2.2 |
| Builds on Flutter 3.47 (iOS) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ⚠️ SwiftPM-only, tools 6.4 |
| Runtime crash risk | — | — | — | — | 💥 launch crash (G4) | — | 💥 launch crash (G4) | — | 💥 `TODO()` on detach | — |
| Verdict | unusable | usable for links | unusable | usable for links | dangerous | Android-only usable | dangerous | unusable | dangerous | **best checker** |

---

## 2. Per-package audit

Each section covers five points:

1. **API:** capabilities and the Dart API surface.
2. **Mechanism:** the native implementation.
3. **Strengths.**
4. **Limitations.**
5. **Code gaps:** line-level.

Code-gap paths are relative to `packages_to_audit/<package>/`.

### 2.1 `esim` 0.0.4

1. **API.**
   - `static Future<int> Esim.isEsim()` returns `1`, `-1` or `-2`. Nothing else.
   - The pubspec also declares Linux, macOS, Windows and web plugin classes. Only the web class (`EsimWeb`) exists.
   - Minimums: Android minSdk 16, iOS 9, Dart `>=2.18.5 <3.0.0`.
2. **Mechanism.**
   - **Android:** none. `EsimPlugin.kt` only answers `getPlatformVersion`.
   - **iOS:** `CTCellularPlanProvisioning().supportsCellularPlan()` (`ios/Classes/SwiftEsimPlugin.swift:20-21`).
3. **Strengths.** The README does tell iOS users to request the eSIM entitlement.
4. **Limitations.** Android doesn't work. iOS returns `false` for every app without the entitlement (G7). No install.
5. **Code gaps.**
   - **Android is dead:** the Dart side uses channel `esimdemo` (`lib/esim.dart:6`), but the Android plugin registers `esim` (`android/.../EsimPlugin.kt:20`). Result: `MissingPluginException` on every Android call. [Read]
   - **Build break:** no `namespace` in `android/build.gradle` (AGP 7.1.2). AGP ≥ 8 rejects it, and Flutter does not inject one (G12). [Read]
   - **Hang:** `SwiftEsimPlugin.handle` (`:12-16`) never calls `result` for unknown methods, so the Dart `Future` never completes. [Read]
   - **Entitlement trap:** relies solely on `supportsCellularPlan()` (G7). [Docs]
   - **Platform declarations without implementations:** `EsimPluginCApi` (Windows) does not exist, so a Windows build fails. [Read]
   - **Not applicable:** model list (none), carrier-privilege trap and Android 14 intent (Android unused), lifecycle leaks (none), LPA validation (no LPA input).

### 2.2 `esim_universal_installer` 1.0.0

1. **API.**
   - `EsimUniversalInstaller.checkCompatibility()` returns `EsimCompatibilityResult(status, platform, isConfirmed, details)`.
   - `isEsimSupported()`.
   - `install({smdp, matchingId, lpa})`, `installOnIos`, `installOnAndroid`, returning `EsimInstallResult(provisioningUrl, platform)`.
   - `EsimProvisioningUrlBuilder` (pure).
   - Exception types: `EsimValidationException`, `EsimUnsupportedPlatformException`, `EsimLaunchException`.
   - Depends on `esim_compatibility` and `url_launcher`.
2. **Mechanism.** Dart only.
   - **Install:** `launchUrl(..., LaunchMode.externalApplication)` with the Apple link (iOS) or Android link (Android).
   - **Checks:** delegated to `esim_compatibility`.
3. **Strengths.**
   - The cleanest Dart design of the 10: injectable launcher, platform and checker, so it's unit-testable.
   - Pure URL builder.
   - An `isConfirmed` flag that honestly marks iOS results as unconfirmed.
   - Typed exceptions.
   - Keeps `$` unencoded to match Apple's documented format.
4. **Limitations.**
   - No native code, so no `isEnabled`, no direct API and no EID.
   - "Install" means "URL opened". Below iOS 17.4, or on Android without the link handler, it opens a browser and still succeeds.
5. **Code gaps.**
   - **iPads always unsupported:** inherited from `esim_compatibility` (§2.6).
   - **No URL encoding:** neither builder encodes anything (`lib/src/provisioning_url_builder.dart:51-52,69`). Characters such as `&`, `#`, `+` or spaces in a matching ID would corrupt the query. [Read]
   - **Lossy iOS fields:** the iOS builder rejects `$` in fields, so it cannot carry the optional OID or confirmation-code-required flag (`LPA:1$smdp$id$oid$1`). The Android builder passes `lpa` unvalidated (`:61-70`). [Read]
   - **Uncaught `FormatException`:** `Uri.parse` on bad input throws in `_installAndroid` (`lib/src/esim_universal_installer.dart:294-304`), before the `try` in `_launchProvisioningUrl` (`:306-327`). [Read]
   - **No version gate:** nothing checks iOS ≥ 17.4 or Android link availability before launching (G9, G10). [Read]
   - **Not applicable:** entitlement trap (not used), carrier-privilege trap and Android 14 intent (not used), lifecycle (pure Dart).

### 2.3 `esim_installer_flutter` 1.2.1

1. **API.** `isSupportESim()`, `installESimProfile({smdpAddress, activationToken})`, `launchIntent({…})`, `instructions()`, `getPlatformVersion()`. Minimums: Android minSdk 21, iOS 12.
2. **Mechanism.**
   - **Android check:** `isEnabled`.
   - **Android install:** `Intent(ACTION_VIEW, Uri.parse("LPA:1$…"))` + `FLAG_ACTIVITY_NEW_TASK`.
   - **iOS check:** model list **and** `supportsCellularPlan()`.
   - **iOS install:** `UIApplication.shared.open(esimsetup link)`.
3. **Strengths.** Separate SM-DP+ and token parameters. iOS uses the Universal Link.
4. **Limitations.**
   - **Android install fails on stock devices:** no stock activity handles the `LPA:` scheme.
   - **iOS install is gated on an entitlement-only API.**
5. **Code gaps.**
   - **No handler for the deep link:** `launchIntent` (`android/.../EsimInstallerFlutterPlugin.kt:43-53`) throws `ActivityNotFoundException`. The `isEsimManagerInstalled()` guard (`:31-36`) is never called. [Read]
   - **Entitlement trap:** `isSupportESim` requires `supportsCellularPlan()` (`ios/Classes/EsimInstallerFlutterPlugin.swift:100`). `installESimProfile` throws `ESIM_NOT_SUPPORTED` when it is false (`lib/esim_installer_flutter_method_channel.dart:32,54`). So **no non-carrier app can install on iOS**. [Docs]
   - **Install-blocking manifest:** declares `<permission android:name="com.your.company.lpa.permission.BROADCAST">`, an AOSP sample placeholder (`android/src/main/AndroidManifest.xml:4-5`). Android refuses to install a second package that declares the same permission name unless it's signed with the same certificate. So two unrelated apps using this plugin cannot coexist. [Docs]
   - **Device models:** the list stops at iPhone 15 (`…Swift:12-72`), so iPhone 16 / 16e / 17 / Air report false. It includes iPads without eSIM support (`iPad6,8`, `6,12`, `7,2`, `7,4`, `7,6`), and has no regional awareness. [Read]
   - **LPA validation:** none. It concatenates `"LPA:1$" + smdp + "$" + token` without encoding (`…method_channel.dart:37-38`). [Read]
   - **Result semantics:** returns `null` immediately after `startActivity`/`open`, never an outcome. [Read]
   - **Not applicable:** carrier-privilege trap (no direct API); Android 14 intent (not used).

### 2.4 `esim_manager` 0.1.0

1. **API.**
   - `isEsimSupported()`, `installEsim(lpa)`, `listProfiles()`, `removeProfile(id)`, `getActiveProfile()`.
   - Streams: `onInstallResult`, `installEvents`.
   - Models: `EsimProfile`, `InstallEvent`.
   - Minimums: Android minSdk 16, iOS 13.
2. **Mechanism.**
   - **Android check:** `isEnabled`, but only on API ≥ 29.
   - **Android install:** `ACTION_VIEW` on the `esimsetup.android.com` link.
   - **iOS check:** model list.
   - **iOS install:** the Apple link via `UIApplication.open`.
3. **Strengths.**
   - Uses the zero-entitlement link on **both** platforms.
   - Safe `getSystemService(EuiccManager::class.java)` null-check (passed the G4 harness).
   - Proper `ActivityAware` cleanup.
4. **Limitations.**
   - Profile list, remove and active-profile are stubs.
   - The result streams never emit.
   - No regional or simulator logic.
5. **Code gaps.**
   - **Dead API:** no native code ever invokes `onInstallResult` on the channel, so `installEvents` and `onInstallResult` never fire (`lib/esim_manager_method_channel.dart:28-47`). [Read]
   - **Wrong iOS model list in both directions (`ios/Classes/EsimManagerPlugin.swift:21-96`).** [Read]
     - *False positives:* Wi-Fi-only iPads (`iPad13,4`, `13,5`, `13,8`, `13,9`, `13,16`, `13,18`, `14,3`, `14,5`, `14,8`, `14,10`, `16,1`, `16,3`, `16,5`).
     - *False negatives:* every 2018–2020 eSIM iPad (iPad Pro 2018/2020, iPad 7th–9th gen, Air 3/4, mini 5), iPad mini 6, iPad Air M3/M4, iPad (A16) and iPad Pro M5.
   - **Type error:** an empty `lpa` makes Android return a `Map` while Dart expects `bool` (`android/.../EsimManagerPlugin.kt:47-50` vs `…method_channel.dart:77`). The resulting `TypeError` isn't caught. [Read]
   - **"Success" means "opened":** `canOpenURL` on `https` is always true, so on iOS < 17.4 Safari opens and `true` is returned (`…Swift:151-169`). [Read]
   - **Android 9 eSIM devices report unsupported:** the check is gated on `Q` (`…Kt:32`). [Read]
   - **Unused privileged permission:** requests `WRITE_EMBEDDED_SUBSCRIPTIONS` in the manifest. Third-party apps can't be granted it. [Read]
   - **Ignored `Package.swift`:** it sits at `ios/Package.swift`, not `ios/esim_manager/Package.swift`, so Flutter ignores it. It also has no `FlutterFramework` dependency. [Read]

### 2.5 `flutter_esim` 0.0.4

1. **API.**
   - `isSupportESim(List<String>? newer)`.
   - `installEsimProfile(String profile)` returns `Future<String>`.
   - `instructions()`.
   - `Stream onEvent` with events `success`, `fail`, `cancel`, `unknown`, `unsupport`.
   - Minimums: Android minSdk 19, iOS 11.
2. **Mechanism.**
   - **Android check:** `isEnabled`.
   - **Android install:** `downloadSubscription(sub, true, PendingIntent)` with a dynamic `BroadcastReceiver`; `startResolutionActivity` on `RESOLVABLE_ERROR`.
   - **iOS check:** model list with substring matching.
   - **iOS install:** `CTCellularPlanProvisioning.addPlan(with:)`.
3. **Strengths.**
   - The only package that implements the **resolvable-error flow**.
   - Uses `RECEIVER_NOT_EXPORTED` on API ≥ 33.
   - Uses an explicit-package mutable `PendingIntent`, which satisfies Android 14's implicit-intent rule.
   - Its event stream covers `cancel` and `unknown`.
   - The README explains the entitlement request.
4. **Limitations.** `downloadSubscription` only works for carrier-authorized profiles (G2). `addPlan` only works for entitled carrier apps (G7). Neither works for a typical reseller app.
5. **Code gaps.**
   - **💥 Launch crash:** `getSystemService(EUICC_SERVICE) as EuiccManager` in `onAttachedToActivity` and `onReattachedToActivityForConfigChanges` (`android/.../FlutterEsimPlugin.kt:216,228`). Under G4 this throws `NullPointerException: null cannot be cast to non-null type android.telephony.euicc.EuiccManager` at startup. [Exec] [Bytecode]
   - **Hang:** the `installEsimProfile` branch (`:119-160`) never calls `result`, so `await installEsimProfile()` never completes on Android. [Read]
   - **Swallowed errors:** `handleResolvableError` has an empty `catch` (`:201`), so a failed resolution emits nothing. The outer `catch` maps every exception to `notImplemented()` (`:177`). [Read]
   - **Lifecycle leaks.** [Read]
     - The receiver is registered on every install (`:131-145`) and never unregistered.
     - `onDetachedFromActivity` and `onDetachedFromActivityForConfigChanges` are empty (`:220-234`), so a static singleton keeps the destroyed `Activity`.
     - Later resolutions can run against a dead activity.
   - **Carrier-privilege trap:** no check of `hasCarrierPrivileges()`, so `EMBEDDED_SUBSCRIPTION_RESULT_ERROR` (G2) is reported as a bare `fail`. Detailed and error codes are discarded (`:93-103`). [Read]
   - **Malformed iOS request, even with the entitlement:** Dart sends only `{profile}`, which becomes `CTCellularPlanProvisioningRequest.address` (`ios/Classes/FlutterEsimPlugin.swift:57`). The example passes a full `"LPA:1$lpa.airalo.com$TEST"`, so the SM-DP+ field gets the whole activation code and `matchingID` is nil. [Read]
   - **Entitlement trap:** `addPlan` is gated on `supportsCellularPlan()` (`ios/Classes/EsimChecker.swift:133-137`), so non-entitled apps always get `unsupport`. iOS replies `"OK"` before the flow even starts. [Docs]
   - **Off-main-thread events:** the `addPlan` completion sends events without dispatching to the main thread (`EsimChecker.swift:137-150`). [Read]
   - **Device models.** [Read]
     - The list stops at iPhone 15.
     - The `newer` override is dropped by Dart, which always sends `[]` (`lib/flutter_esim_method_channel.dart:18`).
     - `identifier.contains(model)` is a substring match (`EsimChecker.swift:105`).
     - It includes non-eSIM iPads.
   - **Phantom exported service:** the manifest merges an exported `.CarrierEuiccProvisioningService` that doesn't exist (`android/src/main/AndroidManifest.xml:10-17`). It also requests the privileged `WRITE_EMBEDDED_SUBSCRIPTIONS`. [Read]
   - **Unparsed LPA:** the raw string goes straight to `DownloadableSubscription.forActivationCode`. [Read]

### 2.6 `esim_compatibility` 1.0.3

1. **API.** `static Future<bool> EsimCompatibility.isEsimCompatible()`. Minimums: Android minSdk 21, iOS 12.
2. **Mechanism.**
   - **Android:** `EuiccManager.isEnabled()` via a Java helper, with null-safe cast.
   - **iOS:** a `utsname` map to a `Model` enum, plus a whitelist switch.
3. **Strengths.**
   - Correct, null-safe Android check.
   - The **only** package that resolves simulators through `SIMULATOR_MODEL_IDENTIFIER` (`ios/Classes/DeviceModel.swift:418-425`).
   - Its iPad identifier map is complete.
4. **Limitations.** Check only. Returns a `bool`, no diagnostics.
5. **Code gaps.**
   - **Every iPad returns `false`:** the `isEsimCompatible()` switch lists only iPhones (`DeviceModel.swift:152-158`), although the map recognises all iPads. [Read]
   - **Speculative identifiers:** `iPhone19,2/19,3/19,7/19,4` for "iPhone 18 Pro / Pro Max / iPhone Duo" (`:366-369`) can't be verified. Unknown identifiers default to `false`, so new devices are false negatives. [Read]
   - **No regional handling:** China XS Max (`iPhone11,4`) is marked supported. [Read]
   - **Debug output:** `print(model)` ships in production (`:427`). The dictionary is rebuilt on every call. [Read]
   - **Unimplemented native call:** `getPlatformVersion` is declared in Dart but not implemented natively. [Read]
   - **Not applicable:** install, entitlement trap, lifecycle, LPA validation.

### 2.7 `flutter_esim_pro` 0.0.3

A **fork of `flutter_esim`**. The Android Kotlin and the Dart method-channel code are identical after renaming the package. The iOS list adds `iPhone17,1–17,4` (the iPhone 16 family) but not `17,5` (16e) or `18,x` (17 / Air / 17e).

Every gap in §2.5 applies at the same line numbers in `android/.../FlutterEsimProPlugin.kt`, including **💥 the launch crash** at `:216,228` [Exec]. The only Dart API difference: `isSupportESim({List<String>? newer})` is a named parameter, and it is still dropped.

### 2.8 `esim_installer` 0.0.5

1. **API.** `static installEsim({required String code})`, `isEsimSupported()`, `getPlatformVersion()`. Minimums: Android minSdk 23, iOS 12.
2. **Mechanism.**
   - **Android install:** `downloadSubscription(…, Executor, DownloadSubscriptionCallback)`, which **doesn't exist**.
   - **iOS install:** `url_launcher` with the Apple link.
   - **iOS check:** none.
3. **Strengths.** On iOS it uses the zero-entitlement link. `ActivityAware` cleanup is correct.
4. **Limitations.**
   - **Android doesn't compile.**
   - **No iOS check:** `isEsimSupported` throws `MissingPluginException` on iOS.
5. **Code gaps.**
   - **💥 Six compile errors.** [Kotlinc]
     - `EuiccManager.DownloadableSubscription` and `EuiccManager.DownloadSubscriptionCallback` are unresolved (`android/.../EsimInstallerPlugin.kt:69,72`).
     - `downloadSubscription` gets too many arguments, with an `Executor` where a `PendingIntent` is expected (`:71-72`).
     - `PluginRegistry.Registrar` is unresolved, removed from the current Flutter embedding (`EsimInstallerPluginRegistrar.kt:11-12`).

     Any app depending on this package fails `flutter build apk`.
   - **Carrier-privilege trap (by design):** even if it compiled, it assumes direct download works (G2) and has no resolution handling. [Docs]
   - **URL encoding:** `Uri.encodeComponent(code)` encodes the `:` and `$` in `carddata` (`lib/esim_installer.dart:25`). That departs from Apple's documented format; untested. [Read]
   - **Silent logging:** `debugPrint('… \$e')` escapes the interpolation, so errors are never logged (`:20`). [Read]
   - **Manifest permissions:** declares `READ_PHONE_STATE`, which merges into host apps and is never requested at runtime. Also declares a non-existent `WRITE_PHONE_STATE`. [Read]

### 2.9 `esimchecker` 0.0.2

1. **API.** `getEsimStatus()` returns the strings `"Support eSIM"` or `"Not Support eSim"`, plus `getPlatformVersion()`. Minimums: Android minSdk 16, iOS 11.
2. **Mechanism.** Android uses `isEnabled`. iOS has **none**: it only answers `getPlatformVersion`.
3. **Strengths.** None beyond a minimal Android check.
4. **Limitations.** Android only, returns strings, AGP 7.3.
5. **Code gaps.**
   - **💥 Crash on detach:** `onDetachedFromActivityForConfigChanges`, `onReattachedToActivityForConfigChanges` and `onDetachedFromActivity` are `TODO()` (`android/.../EsimcheckerPlugin.kt:72-82`). They throw `kotlin.NotImplementedError`, and the engine rethrows it. This fires on any activity destroy, or on a config change the activity doesn't absorb (e.g. `mcc|mnc`). [Exec] [Bytecode]
   - **Unsafe cast:** `getSystemService(...) as EuiccManager` (`:56`). It runs inside a method call, so Flutter converts the failure into a `PlatformException` rather than a crash. [Read]
   - **💥 Build break:** no `namespace` (G12). [Read]

### 2.10 `esim_check` 1.2.2+1

1. **API.** `static Future<bool> EsimCheck.isSupported({includeIosModels, excludeIosModels})`. Never throws; maps errors to `false`. Minimums: Android minSdk 24, iOS 15, Flutter ≥ 3.47.
2. **Mechanism.**
   - **Android:** `isEnabled` on API ≥ 28, null-safe.
   - **iOS:** `utsname` with these rules:
     - `iPhone` major ≥ 12 → supported.
     - `iPhone11,x` → supported, except `11,4`.
     - An explicit cellular-iPad list for majors 7–17.
     - For iPad majors ≥ 18, even minor = cellular.
     - App-supplied include/exclude overrides.
3. **Strengths.**
   - The most accurate iPad list. It matches Apple's eSIM-iPad list and correctly pairs Wi-Fi with cellular identifiers.
   - Forward-compatible rule for new iPhones.
   - App-side overrides.
   - Documents the mainland-China limitation.
   - Modern Swift 6 / SPM.
4. **Limitations.** Check only; returns a `bool`; no diagnostics or confidence level; no simulator model resolution.
5. **Code gaps.**
   - **Kotlin version floor:** uses Kotlin `when` guards (`android/.../EsimCheckPlugin.kt:24`), which need Kotlin ≥ 2.2. Compiling at language level 2.0 or 2.1 fails. [Kotlinc]
   - **SwiftPM only:** no podspec, so CocoaPods projects hit `throwToolExit` (G12). It also declares `swift-tools-version: 6.4` and has no `FlutterFramework` dependency (a warning). [Read]
   - **The China lever doesn't work:** "excludeModels is the lever for China variants" (`…Swift:110-113`), but China variants share identifiers with global models. Excluding them also excludes every global device. [Read]
   - **Wrong entitlement name in the README:** `com.apple.developer.networking.cellular-provider` (G8). [Docs]
   - **Simulators:** return `false` without resolving the simulated model. [Read]

---

## 3. Cross-cutting conclusions

1. **No package does all of the following:**
   - checks `FEATURE_TELEPHONY_EUICC`;
   - returns diagnostics instead of a `bool`;
   - validates LPA strings, including the confirmation-code flag;
   - distinguishes "installed" from "flow launched";
   - avoids every crash class above.
2. **The only zero-entitlement install route that works on both platforms is the provisioning link.** Use the Apple link on iOS 17.4+ and the Android link where a non-browser handler exists. Direct APIs (`downloadSubscription`, `addPlan`) are for carrier-authorized apps only (G2, G7).
3. **`ACTION_START_EUICC_ACTIVATION` is a carrier-app intent (G3).** For a reseller app the LPA may refuse the caller. The useful public, non-carrier system intent is `ACTION_MANAGE_EMBEDDED_SUBSCRIPTIONS`, which "is used by non-LPA app to bring up LUI".
4. **iOS has no reliable public hardware check for non-carrier apps (G7).** A model registry with confidence levels and app overrides is the practical answer. Region can only be a *risk hint*: identifiers do not encode the regional variant.

## 4. Gap → `unified_esim` fix traceability

| Gap (source) | Fix in `unified_esim` |
|---|---|
| Hard cast of `EuiccManager` → launch crash (flutter_esim, flutter_esim_pro, G4) | `getSystemService(EuiccManager::class.java)` null-checked. `FEATURE_TELEPHONY_EUICC` checked first, and reported as its own diagnostic field. |
| `TODO()` lifecycle callbacks (esimchecker); leaked Activity (flutter_esim) | `ActivityAware` fully implemented; activity reference cleared on detach; activity-result listener added and removed per binding. |
| Unregistered receivers and never-completed results (flutter_esim) | One receiver per request with a unique action. Unregistered on completion, timeout or engine detach. Every channel call completes exactly once (guarded reply). |
| Non-existent API, removed v1 embedding (esim_installer) | Public APIs only. Compiled against Android 16 framework classes + the Flutter 3.47.9 embedding. |
| Carrier-privilege trap (esim_installer, flutter_esim) | Direct strategy is opt-in. `hasCarrierPrivileges()` is checked up front. `ERROR` is mapped through `EXTRA_EMBEDDED_SUBSCRIPTION_ERROR_CODE` to typed `EsimErrorCode`s (`carrierPrivilegeMissing`, `invalidActivationCode`, `network`, …). Resolution goes through `startResolutionActivity` with explicit failure reporting. |
| Entitlement trap (esim, esim_installer_flutter, flutter_esim) | iOS Mode B (`supportsCellularPlan`) and direct `addPlan` only run when the app asks for them. Results state that `false` may mean "missing `com.apple.CommCenter.fine-grained`". Install is **never** gated on Mode B. |
| Malformed `CTCellularPlanProvisioningRequest` (flutter_esim) | `LpaActivationCode` is parsed in Dart; `address`, `matchingID` and `confirmationCode` are sent as separate fields. |
| Stale or wrong model lists; iPads always false; Wi-Fi iPads true | A Dart-side, unit-tested registry. Includes esim_check's verified iPad list, rule-based forward compatibility, and confidence levels. App include/exclude overrides are actually forwarded. |
| No simulator or regional handling | Simulator and "iOS app on Mac" detection; simulated-model resolution; CN/HK/MO region **risk warning** (low-confidence, documented). |
| "Opened URL" reported as "installed" | Distinct `EsimInstallStatus` values: `installed`, `launchedExternalFlow`, `userFlowCompletedVerifyInSettings`, `cancelled`, `failed`. Android link launch uses `FLAG_ACTIVITY_REQUIRE_NON_BROWSER` (API 30+), so a browser hand-off is reported as "unavailable" and the next strategy runs. iOS link is gated on 17.4. |
| `RESULT_CANCELED` ambiguity for the system LPA flow (G3, G11) | A permission-free `OnSubscriptionsChangedListener` watches during the flow. `RESULT_CANCELED` with an observed subscription change is reported as `userFlowCompletedVerifyInSettings`, on every API level. |
| No LPA validation or encoding (all) | `LpaActivationCode.parse` handles `LPA:` prefix and case, `1$smdp$id[$oid[$flag]]`, QR payloads and whitespace. It validates the FQDN, rejects `$` in fields and builds links with strict encoding. |
| No namespace / Kotlin ≥ 2.2 / SwiftPM-only (esim, esimchecker, esim_check) | Flutter 3.47 template: `namespace` declared; podspec **and** `Package.swift` (with `FlutterFramework`); no Kotlin 2.2-only syntax. |
| Placeholder `<permission>`, phantom services, unused privileged permissions | The library manifest declares only `<queries>` entries needed to resolve the system eSIM activities. |
