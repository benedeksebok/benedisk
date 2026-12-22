import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MainWindowController!
    private lazy var help = HelpWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.applyAppearance()
        SavedState.restore()
        FunctionKeyMode.install()
        controller = MainWindowController()
        NSApp.mainMenu = makeMenu()
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { controller.shouldTerminate() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @objc func showHelp() { help.makeKeyAndOrderFront(nil) }

    @objc func toggleFunctionKeys(_ sender: NSMenuItem) {
        FunctionKeyMode.isEnabled.toggle()
        sender.state = FunctionKeyMode.isEnabled ? .on : .off
    }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        func fkey(_ n: Int) -> String { String(UnicodeScalar(UInt32(NSF1FunctionKey + n - 1))!) }
        /// With `target: nil` the focused element receives the command.
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = target
        }
        /// An F-key command, plus a hidden twin with ⌘ and the same number (⌘5 = F5): on a MacBook the F keys
        /// need fn by default.
        func addF(_ menu: NSMenu, _ title: String, _ action: Selector, _ n: Int,
                  _ mods: NSEvent.ModifierFlags = [], target: AnyObject? = nil) {
            add(menu, title, action, fkey(n), mods, target: target)
            add(menu, title, action, String(n), mods.union(.command), target: target)
            menu.items.last?.isHidden = true
            menu.items.last?.allowsKeyEquivalentWhenHidden = true
        }
        typealias C = MainWindowController
        let c = controller!

        let app = submenu("BeneDisk")
        add(app, "About BeneDisk", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        addF(app, "Help", #selector(showHelp), 2, target: self)
        app.addItem(.separator())
        add(app, "Hide BeneDisk", #selector(NSApplication.hide(_:)), "h")
        add(app, "Quit BeneDisk", #selector(NSApplication.terminate(_:)), "q")

        let file = submenu("File")
        add(file, "New Tab", #selector(C.newTab), "t", target: c)
        add(file, "Open", #selector(C.openFiles), "o", target: c)
        file.addItem(c.makeOpenWithItem())
        addF(file, "Quick Look", #selector(C.toggleQuickLook), 3, target: c)
        addF(file, "Edit", #selector(C.editFile), 4, target: c)
        file.addItem(.separator())
        addF(file, "Copy to Other Panel…", #selector(C.copyFiles), 5, target: c)
        addF(file, "Move to Other Panel…", #selector(C.moveFiles), 6, target: c)
        addF(file, "Rename…", #selector(C.renameFile), 6, .shift, target: c)
        add(file, "Batch Rename…", #selector(C.batchRename), "r", [.command, .control], target: c)
        addF(file, "New Folder…", #selector(C.newFolder), 7, target: c)
        addF(file, "Move to Trash…", #selector(C.deleteFiles), 8, target: c)
        file.addItem(.separator())
        add(file, "Compress to ZIP", #selector(C.compress), target: c)
        add(file, "Extract Here", #selector(C.extractHere), target: c)
        add(file, "Extract to Other Panel", #selector(C.extractToOther), target: c)
        file.addItem(.separator())
        add(file, "Show in Finder", #selector(C.revealInFinder), "r", [.command, .option], target: c)
        add(file, "Open Terminal in This Folder", #selector(C.openTerminal), "t", [.command, .option], target: c)
        add(file, "Copy Path", #selector(C.copyPath), "c", [.command, .option], target: c)

        let edit = submenu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Find Files…", #selector(C.showSearch), "f", target: c)

        let view = submenu("View")
        add(view, "Preview Sidebar", #selector(C.togglePreview), "P", [.command, .shift], target: c)
        add(view, "Hidden Files", #selector(C.toggleHidden), ".", [.command, .shift], target: c)
        add(view, "Refresh", #selector(C.refresh), "r", target: c)
        view.addItem(.separator())
        add(view, "Colors…", #selector(C.editColors), target: c)
        add(view, "Function Keys Without fn", #selector(toggleFunctionKeys(_:)), target: self)
        view.items.last?.state = FunctionKeyMode.isEnabled ? .on : .off
        add(view, "Save State", #selector(C.saveState), "s", target: c)

        let go = submenu("Go")
        add(go, "Back", #selector(C.goBack), "[", target: c)
        add(go, "Forward", #selector(C.goForward), "]", target: c)
        add(go, "Enclosing Folder", #selector(C.goUp), target: c)
        add(go, "Go to Folder…", #selector(C.goToFolder), "G", [.command, .shift], target: c)
        add(go, "Same Folder in Other Panel", #selector(C.samePath), "=", target: c)
        add(go, "Swap Panels", #selector(C.swapPanels), "u", target: c)

        go.addItem(.separator())
        add(go, "Locations and Favorites", #selector(C.openLocations), "k", target: c)
        add(go, "Add Folder to Favorites", #selector(C.toggleFavorite), "d", target: c)
        add(go, "Edit Favorites…", #selector(C.editFavorites), target: c)

        let window = submenu("Window")
        add(window, "Next Tab", #selector(C.nextTab), "\t", .control, target: c)
        add(window, "Previous Tab", #selector(C.previousTab), "\t", [.control, .shift], target: c)
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Close Tab or Window", #selector(C.closeTab), "w", target: c)
        NSApp.windowsMenu = window

        let helpMenu = submenu("Help")
        add(helpMenu, "Keyboard Shortcuts", #selector(showHelp), "?", target: self)
        NSApp.helpMenu = helpMenu
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
