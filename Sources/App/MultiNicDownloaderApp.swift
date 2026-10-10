//
//  MultiNicDownloaderApp.swift
//  MultiNicDownloader
//
//  App entry point for macOS 14+ native desktop application.
//

import SwiftUI

@main
struct MultiNicDownloaderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {} // Disable unnecessary new window
        }
    }
}
