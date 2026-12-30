import AppKit
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let light = Light()
    private let monitor = LimitMonitor()
    private var statusItem: NSStatusItem!
    private var signals: [DispatchSourceSignal] = []
    private var testMode: LightMode?
    private let model = PanelModel()
    private let statusMenu = NSMenu()
    private var panelView: MenuHostingView<PanelView>?
    private var menuIsOpen = false
    private var aboutWindow: NSWindow?
    private var whatsNewWindow: NSWindow?
    private static let menuGap: CGFloat = 1      // between the menu bar and the menu
    private var testNumber = 0
    private var testStarted = Date.distantPast
    private var testTimer: Timer?
    private static let testLength = 8.0
    private var showInDock = false
    private var showInMenuBar = true
    private var shortcut: Shortcut?
    private var updates: Updates?
    private var updateAnswer: Updates.Answer?       // to a check you asked for
    private var askingForUpdates = false
    private var updateCameByItself = false
    /// What the menu shows about the limit.
    private var limitStatus = LimitStatus.checking

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuIcon.make()

        let saved = UserDefaults.standard
        showInDock = saved.bool(forKey: "showInDock")
        if let value = saved.object(forKey: "showInMenuBar") as? Bool { showInMenuBar = value }
        updateMenuBarIcon()

        // Only visible while the app is in the Dock.
        let appMenu = NSMenu()
        appMenu.delegate = self
        let mainMenu = NSMenu()
        mainMenu.addItem(withTitle: "Caps Pulse", action: nil, keyEquivalent: "").submenu = appMenu
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        mainMenu.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windowMenu
        NSApp.mainMenu = mainMenu
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        shortcut = Shortcut { [weak self] in self?.toggleMenuBar() }
        let updates = Updates(changed: { [weak self] in self?.showUpdate() },
                              found: { [weak self] in self?.announce($0) })
        self.updates = updates
        setUpMenu()
        updates.start()

        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }

        // The light follows the Codex limit only, and the menu always shows it.
        monitor.changed = { [weak self] _ in self?.applyMonitor() }
        monitor.start()
        applyMonitor()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        light.shutDown()
    }

    /// Clicking the Dock icon, or opening the app again, opens the menu in the
    /// menu bar. A hidden icon comes back for as long as the menu is open.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Not through the main queue: the open menu would hold it up, and the
        // light and the menu itself would stop updating.
        let hidden = !statusItem.isVisible
        statusItem.isVisible = true
        perform(#selector(openMenu), with: nil, afterDelay: hidden ? 0.3 : 0)   // macOS places it first
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        return menu
    }

    // MARK: Limit

    /// Takes the current state from the monitor and shows it.
    private func applyMonitor() {
        switch monitor.mode {
        case .off:
            limitStatus = monitor.lastError.map { .unreadable($0) } ?? .normal
        case .blinking, .steady:
            if let snapshot = monitor.snapshot {
                limitStatus = .limitUsed(snapshot)
            }
        }
        updateLight()
        refreshPanel()
        if menuIsOpen { DispatchQueue.main.async { self.fitPanel() } }
    }

    private func updateLight() {
        light.set(testMode ?? monitor.mode)
    }

    @objc private func refreshLimit() {
        monitor.refreshNow()
    }

    // MARK: Menu

    /// A real menu, so its look and behavior are the system's own. The controls
    /// are one custom item in it.
    private func setUpMenu() {
        let actions = PanelActions(
            changeShortcut: { [weak self] in self?.changeShortcut() },
            test: { [weak self] in self?.test($0) },
            refresh: { [weak self] in self?.refreshLimit() },
            toggleLogin: { [weak self] in self?.toggleLogin() },
            toggleDock: { [weak self] in self?.toggleDock() },
            toggleMenuBar: { [weak self] in self?.toggleMenuBar() },
            checkForUpdates: { [weak self] in
                self?.afterMenuCloses { [weak self] in self?.checkForUpdates() }
            },
            toggleAutomaticUpdates: { [weak self] in
                self?.updates?.setAutomatic(!(self?.updates?.automatic ?? true))
                self?.refreshPanel()
            },
            download: { [weak self] in
                self?.afterMenuCloses { [weak self] in self?.updates?.openPage() }
            },
            about: { [weak self] in
                self?.afterMenuCloses { [weak self] in self?.showAbout() }
            },
            quit: { [weak self] in self?.afterMenuCloses { NSApp.terminate(nil) } })
        let view = MenuHostingView(rootView: PanelView(model: model, actions: actions))
        view.wantedTop = { [weak self] in
            (self?.statusItem.button?.window?.frame.minY).map { $0 - Self.menuGap }
        }
        view.keyPressed = { [weak self] in self?.shortcut?.handle($0) ?? false }
        panelView = view
        let item = NSMenuItem()
        item.view = view
        statusMenu.addItem(item)
        // The visible Quit row is part of the view. This one is for the keyboard.
        let quitItem = add(statusMenu, "Quit Caps Pulse", #selector(quit), key: "q")
        quitItem.isHidden = true
        quitItem.allowsKeyEquivalentWhenHidden = true
        statusMenu.delegate = self
        // Attached, so macOS opens it and shows the icon as active by itself.
        statusItem.menu = statusMenu
        refreshPanel()
        fitPanel()
    }

    @objc private func openMenu() {
        statusItem.button?.performClick(nil)
        updateMenuBarIcon()         // in case the menu didn't open
    }

    /// The open menu hangs from the icon, so the icon stays until it closes.
    @objc private func updateMenuBarIcon() {
        statusItem.isVisible = showInMenuBar || menuIsOpen
    }

    private func fitPanel() {
        guard let view = panelView else { return }
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        if view.frame.size != size { view.setFrameSize(size) }
    }

    private func refreshPanel() {
        model.limit = limitStatus
        model.shortcut = shortcut?.combo.text ?? ""
        model.shortcutWorks = shortcut?.isWorking ?? false
        model.recording = shortcut?.isRecording ?? false
        model.launchAtLogin = SMAppService.mainApp.status == .enabled
        model.showInDock = showInDock
        model.showInMenuBar = showInMenuBar
        model.automaticUpdates = updates?.automatic ?? true
        model.newVersion = updates?.available
    }

    private func afterMenuCloses(_ action: @escaping () -> Void) {
        statusMenu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { action() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === statusMenu {
            menuIsOpen = true
            monitor.refreshNow()        // so the numbers are as fresh as possible
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === statusMenu {
            menuIsOpen = false
            shortcut?.cancel()
            perform(#selector(updateMenuBarIcon), with: nil, afterDelay: 0)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusMenu {
            refreshPanel()
            fitPanel()
            return
        }
        // The short menus of the Dock icon and the app itself.
        menu.removeAllItems()
        add(menu, "Check for Updates…", #selector(checkForUpdates))
        add(menu, "About Caps Pulse", #selector(showAbout))
        menu.addItem(.separator())
        add(menu, "Quit Caps Pulse", #selector(quit), key: "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector,
                     key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    // MARK: Choices

    private func changeShortcut() {
        guard let shortcut = shortcut else { return }
        if shortcut.isRecording {
            shortcut.cancel()
            return
        }
        shortcut.record { [weak self] in
            self?.refreshPanel()
            self?.fitPanel()
        }
        panelView?.window?.makeFirstResponder(panelView)
        refreshPanel()
    }

    @objc private func toggleDock() {
        showInDock.toggle()
        UserDefaults.standard.set(showInDock, forKey: "showInDock")
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        refreshPanel()
    }

    private func toggleMenuBar() {
        // The shortcut would hide the only way back, so it simply shows the icon.
        if !showInMenuBar {
            showInMenuBar = true
            UserDefaults.standard.set(showInMenuBar, forKey: "showInMenuBar")
            updateMenuBarIcon()
            refreshPanel()
            fitPanel()                  // a line of help came or went
            return
        }
        showInMenuBar = false
        UserDefaults.standard.set(showInMenuBar, forKey: "showInMenuBar")
        updateMenuBarIcon()
        refreshPanel()
        fitPanel()
    }

    @objc private func checkForUpdates() {
        guard let updates = updates, !askingForUpdates else { return }
        askingForUpdates = true
        Task {
            updateAnswer = await updates.check()
            // Not from here: an open window would hold up the main queue, and the
            // light would stop updating.
            perform(#selector(showUpdateAnswer), with: nil, afterDelay: 0, inModes: [.common])
        }
    }

    /// For an update that the daily check found.
    private func announce(_ version: String) {
        guard !askingForUpdates else { return }
        askingForUpdates = true
        updateCameByItself = true
        updateAnswer = .newer(version)
        // Waits until the menu is closed.
        perform(#selector(showUpdateAnswer), with: nil, afterDelay: 0, inModes: [.default])
    }

    @objc private func showUpdateAnswer() {
        let byItself = updateCameByItself
        updateCameByItself = false
        defer { askingForUpdates = false }
        guard let updates = updates, let answer = updateAnswer else { return }
        updateAnswer = nil
        let alert = NSAlert()
        switch answer {
        case .newer(let version):
            updates.markAnnounced(version)
            alert.messageText = "A new version is available!"
            alert.informativeText = "Caps Pulse Limit \(version) is out! Your current version is: \(Updates.present)."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"      // Escape
            alert.addButton(withTitle: "What’s New?")
        case .upToDate:
            alert.messageText = "You’re up to date!"
            alert.informativeText = "Caps Pulse Limit \(Updates.present) is currently the newest version available."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "What’s New?")
        case .failed:
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = "Check your internet connection, then try again."
            alert.addButton(withTitle: "OK")
        }
        if byItself {
            // In sight, but without taking the keyboard from what you are typing.
            alert.window.level = .floating
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        let choice = alert.runModal()
        switch (answer, choice) {
        case (.newer, .alertFirstButtonReturn): updates.openPage()
        case (.newer, .alertThirdButtonReturn), (.upToDate, .alertSecondButtonReturn): showWhatsNew()
        default: break
        }
    }

    private func showWhatsNew() {
        guard let release = updates?.latest else { return }
        whatsNewWindow?.close()
        let window = NSWindow.plain("What’s New?", WhatsNewView(
            release: release,
            viewChangelog: { [weak self] in self?.updates?.openChangelog() },
            download: { [weak self] in
                self?.whatsNewWindow?.close()
                self?.updates?.openPage()
            },
            done: { [weak self] in self?.whatsNewWindow?.close() }))
        whatsNewWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func showUpdate() {
        refreshPanel()
        if menuIsOpen { DispatchQueue.main.async { self.fitPanel() } }
    }

    @objc private func moveRing() {
        model.testProgress = min(Date().timeIntervalSince(testStarted) / Self.testLength, 1)
    }

    private func test(_ mode: LightMode) {
        testNumber += 1                 // a newer test replaces an older one
        let number = testNumber
        testMode = mode
        testStarted = Date()
        model.testProgress = 0
        model.testing = true
        testTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30, target: self, selector: #selector(moveRing),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)       // also runs while the menu is open
        testTimer = timer
        updateLight()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.testLength) {
            guard number == self.testNumber else { return }
            self.testMode = nil
            self.testTimer?.invalidate()
            self.model.testing = false
            self.updateLight()
        }
    }

    private func toggleLogin() {
        let app = SMAppService.mainApp
        if app.status == .enabled {
            do { try app.unregister() } catch { askForLoginItem() }
        } else {
            do { try app.register() } catch {
                // macOS can hold on to an older copy of the app. Removing that
                // takes it a moment.
                try? app.unregister()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    do { try app.register() } catch { self.askForLoginItem() }
                    self.refreshPanel()
                }
            }
        }
        refreshPanel()
    }

    /// For when macOS leaves this choice to System Settings.
    private func askForLoginItem() {
        statusMenu.cancelTrackingWithoutAnimation()
        // Not from the main queue, which an open window would hold up.
        perform(#selector(showLoginHelp), with: nil, afterDelay: 0.05, inModes: [.common])
    }

    @objc private func showLoginHelp() {
        let alert = NSAlert()
        alert.messageText = "Change this in System Settings"
        alert.informativeText = "macOS didn’t let Caps Pulse change this itself. In Login Items, "
            + "add Caps Pulse to the Open at Login list with +, or remove it with −."
        alert.addButton(withTitle: "Open Login Items")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func showAbout() {
        let window = aboutWindow ?? AboutView.makeWindow()
        aboutWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
