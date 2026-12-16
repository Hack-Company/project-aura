import SwiftUI

@main
struct AuraWatchApp: App {
    @StateObject private var link = AuraLink.shared

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(link)
        }
    }
}
