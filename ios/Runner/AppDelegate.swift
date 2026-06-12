import Flutter
import StoreKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    // Brand cream (#EFE9E0 = lib/app/ui/tokens.dart brand.bg1, same as the
    // LaunchScreen storyboard backgroundColor and Flutter SplashScreen
    // backgroundColor). Without this, UIWindow defaults to white and a
    // brief white flash shows between the iOS launch storyboard ending and
    // the Flutter engine painting its first frame — visible as a 3-stage
    // entrance (storyboard → white blank → Flutter splash) instead of the
    // intended seamless 2-stage transition.
    window?.backgroundColor = UIColor(red: 0.93725, green: 0.91373, blue: 0.87843, alpha: 1.0)
    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Offer-code redemption channel (V1.0.1). RevenueCat's
    // presentCodeRedemptionSheet() routes through its StoreKit-1
    // wrapper, which is nil when the SDK runs in StoreKit-2 mode
    // (purchases_flutter 8.x default on iOS 16+) — the call silently
    // no-ops. The sheet is plain system UI, so we present it
    // ourselves: SK2 API on iOS 16+, SK1 queue API on iOS 15.
    // Transactions created by a redemption flow through the normal
    // StoreKit pipeline, which RC's SK2 listener observes — the
    // Dart-side customer-info listener fires as designed.
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LumiOfferCodes") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "lumi/offer_codes",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "present" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if #available(iOS 16.0, *) {
        let scene = UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .first { $0.activationState == .foregroundActive }
          ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first
        guard let windowScene = scene else {
          result(FlutterError(
            code: "no_scene",
            message: "No active UIWindowScene to present from",
            details: nil
          ))
          return
        }
        Task { @MainActor in
          do {
            try await AppStore.presentOfferCodeRedeemSheet(in: windowScene)
            result(true)
          } catch {
            result(FlutterError(
              code: "present_failed",
              message: error.localizedDescription,
              details: nil
            ))
          }
        }
      } else {
        SKPaymentQueue.default().presentCodeRedemptionSheet()
        result(true)
      }
    }
  }
}
