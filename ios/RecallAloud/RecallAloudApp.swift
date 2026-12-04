import SwiftUI

@main
struct RecallAloudApp: App {
    var body: some Scene {
        WindowGroup {
            WebContainer()
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}
