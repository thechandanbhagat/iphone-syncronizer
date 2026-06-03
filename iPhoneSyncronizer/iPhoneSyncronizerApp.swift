import SwiftUI

@main
struct iPhoneSyncronizerApp: App {
    @StateObject private var deviceManager = DeviceManager()
    @StateObject private var syncManager = SyncManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(deviceManager)
                .environmentObject(syncManager)
        }
        .defaultSize(width: 960, height: 660)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
