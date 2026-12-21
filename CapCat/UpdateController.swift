import SwiftUI
#if canImport(Sparkle)
import Combine
import Sparkle
#endif

/// Manages Sparkle 2 auto-updates for CapCat.
/// Falls back cleanly when the Sparkle Swift package has not been linked yet.
@MainActor
@Observable
final class UpdateController {
    static let shared = UpdateController()

    private(set) var canCheckForUpdates = false

    #if canImport(Sparkle)
    let isAvailable = true
    private let updaterController: SPUStandardUpdaterController
    private var cancellable: AnyCancellable?

    private init() {
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.updaterController = controller
        self.canCheckForUpdates = controller.updater.canCheckForUpdates
        self.cancellable = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                self?.canCheckForUpdates = value
            }
    }

    var automaticallyChecksForUpdates: Bool {
        get { updaterController.updater.automaticallyChecksForUpdates }
        set { updaterController.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }
    #else
    let isAvailable = false

    private init() {}

    var automaticallyChecksForUpdates: Bool {
        get { false }
        set {}
    }

    func checkForUpdates() {
        // Sparkle package not linked in Xcode yet — open GitHub Releases as a fallback.
        if let url = URL(string: "https://github.com/Krittapony/CapCat/releases/latest") {
            NSWorkspace.shared.open(url)
        }
    }
    #endif

    var currentVersionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
