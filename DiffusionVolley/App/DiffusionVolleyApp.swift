import SwiftUI

@main
struct DiffusionVolleyApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var account = Account()

    init() { OverlayFont.register() }

    var body: some Scene {
        WindowGroup {
            Group {
                if let client = account.client {
                    HomeView(client: client)
                } else {
                    SignInView()
                }
            }
            .environment(account)
            .tint(.yellow)
            .preferredColorScheme(.dark)
        }
    }
}
