import AppKit

// A regular app: Dock icon, menu bar, and a main window (or no Dock icon with "Hide app from Dock").
// The wallpaper keeps running after the window is closed, until you quit.
// `--selftest <folder>` runs the built-in feature checks instead and exits.
let app = NSApplication.shared
if CommandLine.arguments.contains("--selftest") {
    let tester = SelfTestDelegate()
    app.delegate = tester
    app.setActivationPolicy(.accessory)
    app.run()
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    // "Hide app from Dock" (Settings) starts it as a menu-bar-only accessory app.
    app.setActivationPolicy(Settings.hideFromDock ? .accessory : .regular)
    app.run()
}
