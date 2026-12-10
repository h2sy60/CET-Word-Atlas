import SwiftUI

@main
struct CETWordAtlasApp: App {
    @StateObject private var store = Store()
    @StateObject private var speech = SpeechService.shared
    @State private var listening = ListeningPlayer.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(speech)
                .environment(listening)
        }
    }
}
