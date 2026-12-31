import CoreTelephony
import Flutter
import UIKit

/// iOS side of `unified_esim`.
///
/// - Compatibility facts are raw (machine identifier, simulator, iOS-on-Mac,
///   OS version, region); the eSIM verdict is computed by the Dart registry so
///   it is unit-testable and app-extensible.
/// - CoreTelephony (`CTCellularPlanProvisioning`) is touched only when Dart asks
///   for Mode B or the direct strategy. It needs the
///   `com.apple.CommCenter.fine-grained` entitlement (`public-cellular-plan`);
///   without it `supportsCellularPlan()` returns `false`.
/// - Every channel call is answered exactly once, on the main thread.
public final class UnifiedEsimPlugin: NSObject, FlutterPlugin {
  private static let channelName = "dev.unifiedesim/unified_esim"

  private let channel: FlutterMethodChannel
  private var directInstallInProgress = false

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = UnifiedEsimPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let reply = SingleReply(result)
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "getCompatibilityDiagnostics":
      reply.send(compatibilityDiagnostics(queryCoreTelephony: args["queryCoreTelephony"] as? Bool ?? false))
    case "getDeviceMetadata":
      reply.send(deviceMetadata(includeEid: args["includeEid"] as? Bool ?? true))
    case "openEsimSettings":
      openAppSettings(reply)
    case "installViaUniversalLink":
      installViaUniversalLink(args, reply)
    case "installViaSystemLpa":
      reply.send(Outcome.unavailable(
        "strategyNotSupported",
        "The system LPA intent exists only on Android."))
    case "installViaDirectApi":
      installViaDirectApi(args, reply)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Compatibility & metadata

  private static func machineIdentifier() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
  }

  private static func regionCode() -> String? {
    if #available(iOS 16.0, *) {
      return Locale.current.region?.identifier
    }
    return Locale.current.regionCode
  }

  private func compatibilityDiagnostics(queryCoreTelephony: Bool) -> [String: Any] {
    var map: [String: Any] = [
      "platform": "ios",
      "machine": Self.machineIdentifier(),
      "systemVersion": UIDevice.current.systemVersion,
      "isIosAppOnMac": ProcessInfo.processInfo.isiOSAppOnMac,
    ]
    #if targetEnvironment(simulator)
      map["isSimulator"] = true
      if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
        map["simulatorModelIdentifier"] = simulated
      }
    #else
      map["isSimulator"] = false
    #endif
    if let region = Self.regionCode() {
      map["regionCode"] = region
    }
    if #available(iOS 17.4, *) {
      map["universalLinkSupported"] = true
    } else {
      map["universalLinkSupported"] = false
    }

    var coreTelephony: [String: Any] = ["queried": queryCoreTelephony]
    if queryCoreTelephony {
      let provisioning = CTCellularPlanProvisioning()
      coreTelephony["supportsCellularPlan"] = provisioning.supportsCellularPlan()
      if #available(iOS 16.0, *) {
        coreTelephony["supportsEmbeddedSim"] = provisioning.supportsEmbeddedSIM
      }
    }
    map["coreTelephony"] = coreTelephony
    return map
  }

  private func deviceMetadata(includeEid: Bool) -> [String: Any] {
    var map: [String: Any] = ["platform": "ios"]
    if includeEid {
      // iOS has no public API for the EID.
      map["eidError"] = "strategyNotSupported"
    }
    let technologies = CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology ?? [:]
    map["radioAccessTechnologies"] = technologies
    return map
  }

  // MARK: - Settings

  /// iOS only allows opening the app's own page in Settings; there is no
  /// public deep link to Cellular settings (private `App-prefs:` URLs are
  /// rejected in App Review).
  private func openAppSettings(_ reply: SingleReply) {
    guard let url = URL(string: UIApplication.openSettingsURLString) else {
      reply.send("none")
      return
    }
    UIApplication.shared.open(url, options: [:]) { opened in
      reply.send(opened ? "appSettings" : "none")
    }
  }

  // MARK: - Strategy 1: Apple Universal Link

  private func installViaUniversalLink(_ args: [String: Any], _ reply: SingleReply) {
    guard #available(iOS 17.4, *) else {
      reply.send(Outcome.unavailable(
        "unsupportedOsVersion",
        "Apple's eSIM Universal Link needs iOS 17.4; older versions open a web page instead."))
      return
    }
    guard let raw = args["url"] as? String,
      let url = URL(string: raw),
      url.scheme == "https",
      url.host == "esimsetup.apple.com"
    else {
      reply.send(Outcome.failed(
        "invalidActivationCode",
        "Expected an https://esimsetup.apple.com provisioning URL."))
      return
    }
    progress(strategy: "universalLink", stage: "openingLink")
    UIApplication.shared.open(url, options: [:]) { opened in
      reply.send(opened
        ? Outcome.launched(handlerVerified: false)
        : Outcome.failed("launchFailed", "iOS refused to open the provisioning link."))
    }
  }

  // MARK: - Strategy 3: CTCellularPlanProvisioning.addPlan

  private func installViaDirectApi(_ args: [String: Any], _ reply: SingleReply) {
    guard !directInstallInProgress else {
      reply.send(Outcome.failed("alreadyInProgress", "Another eSIM installation is running."))
      return
    }
    guard let address = args["smdpAddress"] as? String, !address.isEmpty else {
      reply.send(Outcome.failed("invalidActivationCode", "The SM-DP+ address is missing."))
      return
    }

    let provisioning = CTCellularPlanProvisioning()
    guard provisioning.supportsCellularPlan() else {
      reply.send(Outcome.unavailable(
        "entitlementMissing",
        "supportsCellularPlan() returned false. The app probably lacks the "
          + "com.apple.CommCenter.fine-grained entitlement (public-cellular-plan), "
          + "or the device cannot install an eSIM."))
      return
    }

    // Separate fields: the SM-DP+ address must not contain the whole
    // activation code (a bug in the audited flutter_esim package).
    let request = CTCellularPlanProvisioningRequest()
    request.address = address
    if let matchingId = args["matchingId"] as? String, !matchingId.isEmpty {
      request.matchingID = matchingId
    }
    if let oid = args["oid"] as? String, !oid.isEmpty {
      request.oid = oid
    }
    if let confirmationCode = args["confirmationCode"] as? String, !confirmationCode.isEmpty {
      request.confirmationCode = confirmationCode
    }

    directInstallInProgress = true
    let timeoutMs = (args["timeoutMs"] as? NSNumber)?.intValue ?? 600_000
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) { [weak self] in
      guard !reply.isAnswered else { return }
      self?.directInstallInProgress = false
      reply.send(Outcome.failed("timeout", "addPlan did not complete before the timeout."))
    }

    progress(strategy: "directApi", stage: "awaitingUserFlow")
    provisioning.addPlan(with: request) { [weak self] result in
      DispatchQueue.main.async {
        self?.directInstallInProgress = false
        reply.send(Self.mapAddPlanResult(result))
      }
    }
  }

  /// Maps by raw value so `.cancel` (added after iOS 12) needs no
  /// availability guard: 0 unknown, 1 fail, 2 success, 3 cancel.
  static func mapAddPlanResult(_ result: CTCellularPlanProvisioningAddPlanResult) -> [String: Any] {
    // rawValue is UInt; the Dart side and Outcome take a plain Int.
    let rawValue = result.rawValue
    let code = Int(rawValue)
    switch rawValue {
    case CTCellularPlanProvisioningAddPlanResult.success.rawValue:
      return Outcome.installed(platformCode: code)
    case CTCellularPlanProvisioningAddPlanResult.fail.rawValue:
      return Outcome.failed("profileInstallFailed", "CoreTelephony reported failure.", platformCode: code)
    case 3:
      return Outcome.cancelled(platformCode: code)
    default:
      return Outcome.failed(
        "unknown",
        "CoreTelephony returned .unknown. It does so immediately when the entitlement is "
          + "missing or the request is invalid.",
        platformCode: code)
    }
  }

  private func progress(strategy: String, stage: String) {
    channel.invokeMethod("onInstallProgress", arguments: ["strategy": strategy, "stage": stage])
  }
}

/// Answers a `FlutterResult` exactly once, on the main thread.
final class SingleReply {
  private let result: FlutterResult
  private(set) var isAnswered = false

  init(_ result: @escaping FlutterResult) {
    self.result = result
  }

  func send(_ value: Any?) {
    let deliver = { [self] in
      guard !isAnswered else { return }
      isAnswered = true
      result(value)
    }
    if Thread.isMainThread {
      deliver()
    } else {
      DispatchQueue.main.async(execute: deliver)
    }
  }
}

/// Builders for the status maps decoded by `NativeInstallOutcome` in Dart.
enum Outcome {
  static func installed(platformCode: Int) -> [String: Any] {
    ["status": "installed", "platformCode": platformCode]
  }

  static func launched(handlerVerified: Bool) -> [String: Any] {
    ["status": "launched", "handlerVerified": handlerVerified]
  }

  static func cancelled(platformCode: Int) -> [String: Any] {
    ["status": "cancelled", "platformCode": platformCode]
  }

  static func failed(_ errorCode: String, _ message: String, platformCode: Int? = nil) -> [String: Any] {
    var map: [String: Any] = ["status": "failed", "errorCode": errorCode, "message": message]
    if let platformCode {
      map["platformCode"] = platformCode
    }
    return map
  }

  static func unavailable(_ errorCode: String, _ message: String) -> [String: Any] {
    ["status": "unavailable", "errorCode": errorCode, "message": message]
  }
}
