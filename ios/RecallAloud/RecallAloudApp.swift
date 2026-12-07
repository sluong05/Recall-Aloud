import SwiftUI

extension Notification.Name {
    /// Posted with a file URL when a deck is opened from Files, AirDrop or the share sheet.
    static let raOpenDeck = Notification.Name("RecallAloudOpenDeck")
}

@main
struct RecallAloudApp: App {
    var body: some Scene {
        WindowGroup {
            WebContainer()
                .ignoresSafeArea(.container, edges: .bottom)
                .onOpenURL { url in
                    NotificationCenter.default.post(name: .raOpenDeck, object: url)
                }
        }
    }
}
