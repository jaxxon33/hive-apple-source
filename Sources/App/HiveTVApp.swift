import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct HiveTVApp: App {
    @StateObject private var store: HiveStore = {
        #if HIVE2 && HIVE_UI_TEST && os(iOS)
        precondition(Bundle.main.bundleIdentifier == "au.net.x.hive2pad.setuptest",
                     "Physical setup testing requires the separate Hive Setup Test app")
        #endif
        #if HIVE2 && os(macOS)
        #if HIVE_UI_TEST
        precondition(HiveCredentialScope.isolatedMacHost(
            bundleID: Bundle.main.bundleIdentifier,
            group: HiveCredentialScope.signedKeychainGroup()),
            "UI fixtures require their isolated app identity and keychain group")
        #else
        precondition(!CommandLine.arguments.contains("-hiveUITest"),
                     "Run Mac fixtures using Hive2MacUITestHost")
        #endif
        #endif
        let store = HiveStore()
        #if HIVE2 && HIVE_UI_TEST && os(macOS)
        HostedTests.store = store
        #endif
        return store
    }()
    #if os(macOS)
    @NSApplicationDelegateAdaptor(ShortWindowLaunch.self) private var shortWindowLaunch
    #endif
    #if os(iOS) && HIVE2
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate
    #endif
    #if os(macOS)
    @AppStorage(HiveTextScale.key) private var textScale = HiveTextScale.standard
    #endif
    @AppStorage(HiveAppearance.key) private var appearance = HiveAppearance.dark

    #if HIVE2 && os(iOS)
    init() {
        // A message from the Watch can launch the app in the background; the bridge
        // must be listening by then, before any scene exists.
        WatchBridge.shared.activate()
    }
    #endif

    var body: some Scene {
        WindowGroup {
            #if os(macOS)
            RootView()
                .environmentObject(store)
                .preferredColorScheme(appearance.scheme)
                .hiveTextScale(CGFloat(textScale))
                .frame(minWidth: 720, minHeight: DesktopWindow.short ? 360 : 520)
            #else
            RootView()
                .environmentObject(store)
                .preferredColorScheme(appearance.scheme)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: DesktopWindow.short ? 900 : 1100, height: DesktopWindow.short ? 360 : 760)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Bigger Text") { textScale = HiveTextScale.clamped(textScale + 0.1) }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Smaller Text") { textScale = HiveTextScale.clamped(textScale - 0.1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Default Text Size") { textScale = HiveTextScale.standard }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
        #endif
        #if HIVE2 && os(macOS)
        WindowGroup("Image", id: ImageWindowRequest.windowID, for: ImageWindowRequest.self) { $request in
            if let request {
                ImageWindow(request: request)
                    .environmentObject(store)
                    .preferredColorScheme(appearance.scheme)
                    .hiveTextScale(CGFloat(textScale))
            }
        }
        .commandsRemoved()
        #endif
    }
}

#if HIVE2 && HIVE_UI_TEST && os(macOS)
/// Tests that run inside the isolated test app use its own state and windows.
@MainActor enum HostedTests { static weak var store: HiveStore? }
#endif

#if os(macOS)
/// The acceptance fixture launches with `-desktopShortWindow YES`. A normal window stays 520pt tall.
private enum DesktopWindow {
    /// Command-line arguments win. A restored window frame otherwise keeps the normal 1100×760 size.
    static var short: Bool {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "-desktopShortWindow"), index + 1 < args.count {
            return ["yes", "true", "1"].contains(args[index + 1].lowercased())
        }
        return UserDefaults.standard.bool(forKey: "desktopShortWindow")
    }
}

/// A restored frame ignores defaultSize. The acceptance launch turns restoration off and still pins the window once it exists.
private final class ShortWindowLaunch: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard DesktopWindow.short else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.pin() }
    }

    private func pin() {
        let window = NSApp.windows.first { $0.canBecomeMain }
        if window == nil {
            NSApp.sendAction(Selector(("newWindow:")), to: nil, from: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.resizeExisting() }
            return
        }
        resizeExisting()
    }

    private func resizeExisting() {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else {
            NSLog("Hive short launch has no main window. windows=\(NSApp.windows.count)")
            return
        }
        window.isRestorable = false
        var frame = window.frame
        frame.size = NSSize(width: 900, height: 380)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin = NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
        }
        window.setFrame(frame, display: true)
        window.makeKeyAndOrderFront(nil)
        NSLog("Hive short window \(Int(window.frame.width))x\(Int(window.frame.height)) visible=\(window.isVisible)")
    }
}
#endif
