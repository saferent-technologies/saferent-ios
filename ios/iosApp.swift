//
//  iosApp.swift
//  SafeRent
//

import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppFonts.register()
        // Segmented pickers: shrink a long label to fit instead of cutting it with "...".
        let segLabel = UILabel.appearance(whenContainedInInstancesOf: [UISegmentedControl.self])
        segLabel.adjustsFontSizeToFitWidth = true
        segLabel.minimumScaleFactor = 0.6
        segLabel.numberOfLines = 1
        FirebaseSetup.configure()
        // Needed for Firebase phone auth's silent push check (no permission prompt for this).
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PhoneAuth.shared.setAPNSToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Log.w("SafeRent-Push", "APNs registration failed")
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        if PhoneAuth.shared.handleRemoteNotification(userInfo) { completionHandler(.noData); return }
        completionHandler(.noData)
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        PhoneAuth.shared.handleOpenURL(url)
    }
}

@main
struct iosApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView(app: app)
                .onOpenURL { _ = PhoneAuth.shared.handleOpenURL($0) }
        }
    }
}
