import SwiftUI
import Combine

@main
enum DevCommandEntry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count == 4, args[1] == "--clone-install" {
            guard StorageSafety.realDirectory(args[2]), clonefile(args[2], args[3], UInt32(CLONE_NOFOLLOW)) == 0 else {
                exit(EXIT_FAILURE)
            }
            exit(EXIT_SUCCESS)
        }
        DevCommandApp.main()
    }
}

struct DevCommandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            RootView()
        } label: {
            Image(nsImage: Brand.menu).renderingMode(.template)
                .accessibilityLabel("DevCommand")
            if SettingsBuild.current.isPreview { Text("Preview") }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}

/// Launch-time setup that can't wait for a view: the popover's content isn't built until it is
/// first opened, and the global shortcut has to work before that.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appearanceObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Apply to both the menu extra and Settings. nil restores live system appearance.
        appearanceObserver = SettingsStore.shared.$appearance.sink { choice in
            NSApp.appearance = choice.nativeAppearance
        }
        GlobalHotKey.shared.apply(Preferences.hotKey)
        StorageMonitor.shared.schedule()
    }
}
