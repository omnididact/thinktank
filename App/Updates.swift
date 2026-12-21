import Combine
import Sparkle

/// App updates through Sparkle: signed, and checked in the background only once the person agrees to it.
@MainActor final class Updates: ObservableObject {
    @Published private(set) var canCheck = false
    let running: Bool
    private let controller: SPUStandardUpdaterController
    var updater: SPUUpdater { controller.updater }

    /// Mock runs never start it: no network calls, no change to the real preferences.
    init(start: Bool) {
        running = start
        controller = SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    /// Sparkle keeps this setting itself.
    var automatic: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); updater.automaticallyChecksForUpdates = newValue }
    }
}
