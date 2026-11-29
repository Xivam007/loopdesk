import AppKit

// A regular app: Dock icon, menu bar, and a main window.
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
    app.setActivationPolicy(.regular)
    app.run()
}
