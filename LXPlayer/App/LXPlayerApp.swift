import SwiftUI

@main
struct LXPlayerApp: App {
    @StateObject private var sourceStore: SourceStore
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerManager
    @StateObject private var downloads: DownloadManager

    @MainActor
    init() {
        let sourceStore = SourceStore()
        let library = LibraryStore()
        _sourceStore = StateObject(wrappedValue: sourceStore)
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: PlayerManager(
            sourceStore: sourceStore, library: library))
        _downloads = StateObject(wrappedValue: DownloadManager(
            sourceStore: sourceStore, library: library))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(sourceStore)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(downloads)
                .tint(.red)
                .task {
                    await sourceStore.initializeEnabledSources()
                }
        }
    }
}
