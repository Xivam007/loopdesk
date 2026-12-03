import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: AppModel!
    private var window: NSWindow?
    private var statusItem: NSStatusItem!
    private var stateObserver: Any?
    private var lockHotKey: HotKey?

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        model.onHideFromDockChange = { [weak self] hidden in self?.applyDockVisibility(hidden: hidden) }
        buildMainMenu()
        buildStatusItem()
        stateObserver = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusIcon() }
        }
        lockHotKey = HotKey { [weak self] in self?.model.lockOrExplain() }   // ⌃⌥⌘L from any app
        Log.write("launched")
        showWindow()
    }

    /// Clicking the Dock icon, or opening the app from Launchpad / Finder / Spotlight while it runs.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Log.write("reopened: showing window")
        showWindow()
        return true
    }

    /// Closing the window leaves the wallpaper playing; quit with ⌘Q, the Dock or the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Window

    /// Hidden: an accessory app (no Dock icon, no app switcher entry); the wallpaper, lock screen,
    /// ⌃⌥⌘L and the menu-bar icon keep working. Shown: a regular app with a Dock icon.
    func applyDockVisibility(hidden: Bool) {
        NSApp.setActivationPolicy(hidden ? .accessory : .regular)
        window?.collectionBehavior.insert(.fullScreenPrimary)
        Log.write(hidden ? "hidden from Dock" : "shown in Dock")
        // Changing the policy can send the window behind other apps; bring it back if it was open.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window, window.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc func showWindow() {
        if window == nil {
            let host = NSHostingController(rootView: MainView(model: model))
            let win = NSWindow(contentViewController: host)
            win.title = "Loopdesk"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.titlebarAppearsTransparent = true
            // Glass over the live wallpaper: no title text (the glass toolbar sits in that strip),
            // follows light / dark mode.
            win.titleVisibility = .hidden
            // Real full screen from the green button, even when hidden from the Dock (an accessory app's
            // windows otherwise only "fill" the screen).
            win.collectionBehavior.remove([.fullScreenAuxiliary, .fullScreenNone])
            win.collectionBehavior.insert(.fullScreenPrimary)
            win.setContentSize(NSSize(width: 1120, height: 920))
            win.contentMinSize = NSSize(width: 980, height: 680)
            win.isReleasedWhenClosed = false
            win.setFrameAutosaveName("LoopdeskMainWindow")
            // Restore the last size/position, but never smaller than the two-column layout needs.
            if !win.setFrameUsingName("LoopdeskMainWindow") || win.contentLayoutRect.width < 980 {
                win.setContentSize(NSSize(width: 1120, height: 920))
                win.center()
            }
            window = win
            for (name, label) in [(NSWindow.willEnterFullScreenNotification, "will enter"),
                                  (NSWindow.didEnterFullScreenNotification, "did enter"),
                                  (NSWindow.didExitFullScreenNotification, "did exit")] {
                NotificationCenter.default.addObserver(forName: name, object: win, queue: .main) { _ in
                    Log.write("full screen: \(label)")
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if CommandLine.arguments.contains("--fullscreen"), window?.styleMask.contains(.fullScreen) == false {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let w = self?.window else { return }
                Log.write("fullscreen request: behavior=\(w.collectionBehavior.rawValue) key=\(w.isKeyWindow) active=\(NSApp.isActive) max=\(w.maxSize) contentMax=\(w.contentMaxSize)")
                w.toggleFullScreen(nil)
            }
        }
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }   // no field focused on open
    }

    // MARK: App menu bar (Loopdesk / File / Edit / Window)

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Loopdesk", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Loopdesk", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Loopdesk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        addItem(fileMenu, "Choose Video…", #selector(chooseVideo), key: "o")
        addItem(fileMenu, "Choose Folder…", #selector(chooseFolder), key: "O")
        fileMenu.addItem(.separator())
        addItem(fileMenu, "Pause / Resume", #selector(togglePause), key: "p")
        addItem(fileMenu, "Next Video", #selector(nextVideo), key: "n")
        fileMenu.addItem(.separator())
        let lockItem = addItem(fileMenu, "Lock with Live Wallpaper", #selector(lockNow), key: "l")
        lockItem.keyEquivalentModifierMask = [.command, .option, .control]
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let fullScreen = windowMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.control, .command]
        addItem(windowMenu, "Loopdesk", #selector(showWindow), key: "0")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    // MARK: Menu-bar extra (quick controls while the window is closed)

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let name = model.isPlaying ? "play.rectangle.on.rectangle" : "pause.rectangle"
        statusItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Loopdesk")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refresh()
        menu.removeAllItems()
        let header = NSMenuItem(title: model.statusText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        addItem(menu, "Open Loopdesk…", #selector(showWindow))
        addItem(menu, model.userPaused ? "Resume" : "Pause", #selector(togglePause))
        if model.canGoNext { addItem(menu, "Next Video", #selector(nextVideo)) }
        addItem(menu, "Choose Video…", #selector(chooseVideo))
        addItem(menu, "Lock with Live Wallpaper  ⌃⌥⌘L", #selector(lockNow))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Loopdesk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    // MARK: Actions

    @objc private func chooseVideo() { model.chooseVideo() }
    @objc private func chooseFolder() { model.chooseFolder() }
    @objc private func togglePause() { model.togglePause() }
    @objc private func nextVideo() { model.nextVideo() }
    @objc private func lockNow() { model.lockOrExplain() }

    @discardableResult
    private func addItem(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }
}
