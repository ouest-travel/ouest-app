import SwiftUI
import TipKit

@main
struct OuestApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var authViewModel = AuthViewModel()
    @State private var pendingDeepLink: DeepLinkRouter.Destination?

    init() {
        try? Tips.configure()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(authViewModel)
                .environment(\.pendingDeepLink, $pendingDeepLink)
                .onOpenURL { url in
                    // Custom scheme (ouest://) — legacy + QR codes
                    pendingDeepLink = DeepLinkRouter.parse(url: url)
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    // Universal Links (https://ouest.travel/join/...)
                    if let url = activity.webpageURL {
                        pendingDeepLink = DeepLinkRouter.parse(url: url)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .notificationTapped)) { _ in
                    openTappedNotification()
                }
                // A tap that launches the app can arrive before the line above is listening.
                .onAppear { openTappedNotification() }
        }
    }

    private func openTappedNotification() {
        guard let userInfo = NotificationDelegate.shared.takeTappedPayload(),
              let destination = DeepLinkRouter.destination(fromPush: userInfo) else { return }
        pendingDeepLink = destination
    }
}
