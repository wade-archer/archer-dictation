// The app around the dictation program: its windows, its menus, and starting it once everything's ready.

import AppKit
import SwiftUI

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, HSHost {
  static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Archer Dictation")
  var base = App.folder
  lazy var setup = Setup(base: base, model: SpeechModel(folder: base.appendingPathComponent("models")))
  private(set) lazy var settings = Settings()
  private(set) var setupWindow: NSWindow?, settingsWindow: NSWindow?
  var settle: () -> Bool = Place.settle, reopen: () -> Void = { Place.reopen() }, pace = 5.0
  private var awake: NSObjectProtocol?, leaving = false
  private var finished: Bool { Saved.store.bool(forKey: "finished") }

  func applicationDidFinishLaunching(_ note: Notification) {
    NSApp.mainMenu = Self.menu()
    guard settle() else { return }
    NSApp.setActivationPolicy(.accessory)
    // macOS slows down apps you can't see, and then a key press is noticed late. The Mac can still go to sleep.
    awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Listening for the talk key")
    setup.start = { [weak self] in self?.startProgram() }
    setup.trouble = { [weak self] in if self?.setupWindow == nil { self?.showSetup() } }
    if finished { begin(tries: 8) } else { showSetup() }
  }

  /// Just after you log in, macOS can take a moment to know what's allowed. So look a few times before asking.
  private func begin(tries: Int) {
    setup.look()
    if setup.step == .tryIt && setup.model.state == .ready { return startProgram() }
    if tries == 0 { return showSetup() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.begin(tries: tries - 1) }
  }

  private func startProgram() {
    if Program.isRunning { return }
    Program.isRunning = Program.open(base, self)
    if !Program.isRunning { return Place.fail("Part of the app is missing or damaged. Download it again from archerworks.com.au.") }
    Program.call("start")
    if setupWindow == nil { setup.stopWatching() }
    stillAllowed()
  }

  /// Somebody can switch Accessibility off again in System Settings, and then no key press ever arrives. Starting afresh
  /// shows the page that asks for it, or just carries on if it's back.
  private func stillAllowed() {
    var missed = 0
    Timer.scheduledTimer(withTimeInterval: pace, repeats: true) { [weak self] timer in
      guard Program.isRunning else { return timer.invalidate() }       // it's being removed
      let allowed = Mac.mayType()
      if !allowed { missed += 1 }
      if missed == 0 || (!allowed && missed < 3) || (Program.call("status") as? [String: Any])?["busy"] as? Bool == true { return }
      timer.invalidate()
      self?.relaunch()
    }
  }

  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if let w = setupWindow { Mac.show(w) } else if Program.isRunning { openSettings("general") } else { showSetup() }
    return false
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
  func applicationWillTerminate(_ note: Notification) {
    setup.model.stop()
    Program.call("stop")
    Program.isRunning = false
    hs_close()
  }

  // ---------------------------------------------------------------- windows

  func window(_ title: String, _ view: some View, dark: Bool) -> NSWindow {
    let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    if dark {
      w.styleMask.insert(.fullSizeContentView)
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.isMovableByWindowBackground = true
      w.appearance = NSAppearance(named: .darkAqua)
      w.backgroundColor = NSColor(Color.night)
    }
    w.title = title
    let host = NSHostingView(rootView: view)
    if dark { host.safeAreaRegions = [] }
    w.contentView = host
    w.setContentSize(host.fittingSize)
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.center()
    return w
  }

  private func showSetup() {
    if setupWindow == nil {
      setupWindow = window("Archer Dictation", SetupView(setup: setup) { [weak self] in self?.setupWindow?.close() }, dark: true)
      setup.arrived = { [weak self] in if let w = self?.setupWindow { Mac.show(w) } }
    }
    setup.watch()
    Mac.show(setupWindow!)
  }

  func windowWillClose(_ note: Notification) {
    let w = note.object as? NSWindow
    if w === settingsWindow { settings.saveWords() }
    if w === setupWindow {
      setupWindow = nil
      let nearly = setup.step == .tryIt && setup.model.isComing         // dictation starts by itself once the speech model is here
      if !nearly { setup.stopWatching() }
      if Program.isRunning || nearly { Saved.store.set(true, forKey: "finished") } else if !leaving { return NSApp.terminate(nil) }    // it carries on from here next time
    }
    DispatchQueue.main.async { if self.setupWindow == nil && self.settingsWindow?.isVisible != true { NSApp.setActivationPolicy(.accessory) } }
  }

  // ---------------------------------------------------------------- what the program asks for (never while it's in the middle of something)

  func quit() { DispatchQueue.main.async { self.leaving = true; NSApp.terminate(nil) } }
  func relaunch() { DispatchQueue.main.async { self.leaving = true; self.reopen() } }
  func openSettings(_ page: String) {
    DispatchQueue.main.async {
      self.settings.load()
      self.settings.page = page
      if self.settingsWindow == nil {
        self.settingsWindow = self.window("Archer Dictation", SettingsView(settings: self.settings, version: Place.version) { [weak self] in if let self { Place.removeEverything(base: self.base) } }, dark: false)
      }
      Mac.show(self.settingsWindow!)
    }
  }
  func windowDidBecomeKey(_ note: Notification) { if note.object as? NSWindow === settingsWindow { settings.load() } }

  @objc func showGeneral() { if Program.isRunning { openSettings("general") } }
  @objc func showAbout() { if Program.isRunning { openSettings("about") } else { NSApp.orderFrontStandardAboutPanel(nil) } }

  // The menus at the top of the screen while a window is open. Without an Edit menu, ⌘V wouldn't work in it.
  private static func menu() -> NSMenu {
    func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
      let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
      i.keyEquivalentModifierMask = mods
      return i
    }
    func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
      let m = NSMenu(title: title), i = NSMenuItem()
      items.forEach(m.addItem)
      i.submenu = m
      return i
    }
    let main = NSMenu()
    main.addItem(menu("Archer Dictation", [item("About Archer Dictation", #selector(showAbout)), .separator(), item("Settings…", #selector(showGeneral), ","), .separator(),
      item("Hide Archer Dictation", #selector(NSApplication.hide(_:)), "h"), item("Quit Archer Dictation", #selector(NSApplication.terminate(_:)), "q")]))
    main.addItem(menu("Edit", [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(), item("Cut", #selector(NSText.cut(_:)), "x"),
      item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")]))
    main.addItem(menu("Window", [item("Minimise", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Close", #selector(NSWindow.performClose(_:)), "w")]))
    return main
  }
}
