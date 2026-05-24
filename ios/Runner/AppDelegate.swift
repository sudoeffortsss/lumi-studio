import Flutter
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
  }
}
