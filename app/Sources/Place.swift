// Where the app lives. macOS only remembers what you've allowed an app, and only opens it at login, if it
// stays in one place. So there's one copy, in Applications, and one running at a time.

import AppKit

enum Place {
  static var me: URL { Bundle.main.bundleURL }
  static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

  static func version(of app: URL) -> String? {
    NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
  }
  static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
  /// Is every file in that copy still the way it was made?
  static func isWhole(_ app: URL) -> Bool {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
    return SecStaticCodeCheckValidity(code, [.noNetworkAccess, SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate)], nil) == errSecSuccess
  }
  /// Should this version take that copy's place? If it's damaged too, or downloading it again wouldn't help.
  static func replaces(_ there: URL, with mine: String = version) -> Bool {
    guard let theirs = version(of: there) else { return true }
    return isNewer(mine, than: theirs) || !isWhole(there)
  }
  static func isInstalled(_ app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
    let folder = app.standardizedFileURL.deletingLastPathComponent().path
    return folder == "/Applications" || folder.hasPrefix("/Applications/") || folder == home.appendingPathComponent("Applications").path
  }

  /// Opens this copy, or another, and closes this one. The new one waits until this one has gone.
  static func reopen(at app: URL = me, _ failed: @escaping (String) -> Void = { _ in }) {
    let how = NSWorkspace.OpenConfiguration()
    how.createsNewApplicationInstance = true
    how.arguments = ["--after", "\(getpid())"]
    NSWorkspace.shared.openApplication(at: app, configuration: how) { _, error in
      DispatchQueue.main.async { if let error { failed(error.localizedDescription) } else { NSApp.terminate(nil) } }
    }
  }

  /// At the start: false means another copy takes over from here.
  static func settle() -> Bool {
    let a = CommandLine.arguments
    if let i = a.firstIndex(of: "--after"), i + 1 < a.count, let old = pid_t(a[i + 1]) {
      for _ in 0..<100 where kill(old, 0) == 0 { usleep(100_000) }
    }
    let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").first { $0 != .current && !$0.isTerminated }
    if let other, let place = other.bundleURL {
      let theirs = version(of: place) ?? "0"
      guard isNewer(version, than: theirs) else { return hand(over: place) }
      guard ask("Update Archer Dictation to \(version)?", "Version \(theirs) is running at the moment. Your words, corrections and settings stay as they are.", "Update", "Cancel") else { NSApp.terminate(nil); return false }
      other.terminate()
      for _ in 0..<50 where !other.isTerminated { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
      if !other.isTerminated { other.forceTerminate() }
    }
    if isInstalled(me) { return true }
    let there = target()
    let theirs = version(of: there)
    if !replaces(there) { return hand(over: there) }
    if other == nil {
      let more = theirs.map { " It replaces version \($0) there. Your words, corrections and settings stay as they are." } ?? ""
      guard ask("Move Archer Dictation to your Applications folder?", "It has to stay in one place, so macOS remembers what you allow it to do." + more, "Move it there", "Quit") else { NSApp.terminate(nil); return false }
    }
    do { reopen(at: try install(me, at: there)) { fail("It's in your Applications folder, but it didn't open. \($0)") } } catch { fail("Couldn't move it: \(error.localizedDescription)\n\nDrag Archer Dictation into your Applications folder yourself, then open it there.") }
    return false
  }

  private static func hand(over: URL) -> Bool {
    NSWorkspace.shared.openApplication(at: over, configuration: NSWorkspace.OpenConfiguration()) { _, _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
    return false
  }

  static func target() -> URL {
    let fm = FileManager.default, name = "Archer Dictation.app"
    let own = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), all = URL(fileURLWithPath: "/Applications")
    if fm.fileExists(atPath: own.appendingPathComponent(name).path) || !fm.isWritableFile(atPath: all.path) { return own.appendingPathComponent(name) }
    return all.appendingPathComponent(name)
  }

  /// Copies the app beside where it's going, then swaps the two, so nothing that goes wrong leaves you without one.
  static func install(_ app: URL, at there: URL) throws -> URL {
    let fm = FileManager.default, folder = there.deletingLastPathComponent()
    let new = folder.appendingPathComponent(".Archer Dictation being moved.app")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try? fm.removeItem(at: new)
    do {
      try fm.copyItem(at: app, to: new)
      forgetItWasDownloaded(new)                       // you've just allowed it. Otherwise macOS asks again
      if fm.fileExists(atPath: there.path) { _ = try fm.replaceItemAt(there, withItemAt: new, options: .usingNewMetadataOnly) } else { try fm.moveItem(at: new, to: there) }
    } catch { try? fm.removeItem(at: new); throw error }
    return there
  }

  private static func forgetItWasDownloaded(_ app: URL) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
    p.arguments = ["-dr", "com.apple.quarantine", app.path]
    p.standardError = FileHandle.nullDevice
    if (try? p.run()) != nil { p.waitUntilExit() }
  }

  static func ask(_ title: String, _ text: String, _ yes: String, _ no: String, careful: Bool = false) -> Bool {
    let a = NSAlert()
    (a.messageText, a.informativeText) = (title, text)
    let button = a.addButton(withTitle: yes)
    a.addButton(withTitle: no)
    if careful { button.hasDestructiveAction = true; button.keyEquivalent = ""; a.alertStyle = .critical }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    return a.runModal() == .alertFirstButtonReturn
  }
  static func fail(_ text: String) {
    let a = NSAlert()
    (a.messageText, a.informativeText) = ("Something went wrong", text)
    NSApp.activate(ignoringOtherApps: true)
    a.runModal()
    NSApp.terminate(nil)
  }

  /// Takes the app and everything it saved off this Mac.
  static func removeEverything(base: URL) {
    guard ask("Remove Archer Dictation?", "This also removes the speech model, your words, everything it has learned and any history. It can't be undone.", "Remove", "Cancel", careful: true) else { return }
    Program.call("stop")
    Program.isRunning = false
    hs_close()
    _ = LoginItem.set(false)
    let fm = FileManager.default, id = Bundle.main.bundleIdentifier ?? "au.com.archerworks.dictation"
    try? fm.removeItem(at: base)
    let library = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
    for left in ["Caches/\(id)", "HTTPStorages/\(id)", "Saved Application State/\(id).savedState"] { try? fm.removeItem(at: library.appendingPathComponent(left)) }
    var path = [CChar](repeating: 0, count: Int(PATH_MAX))
    if confstr(_CS_DARWIN_USER_CACHE_DIR, &path, path.count) > 0 {     // graphics code macOS prepared for the speech engine
      for name in [id, id + ".transcriber"] { try? fm.removeItem(at: URL(fileURLWithPath: String(cString: path)).appendingPathComponent(name)) }
    }
    let p = Process()                                                  // what you'd allowed it in System Settings
    p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
    p.arguments = ["reset", "All", id]
    (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
    if (try? p.run()) != nil { p.waitUntilExit() }
    NSWorkspace.shared.recycle([me]) { _, error in
      DispatchQueue.main.async {
        let a = NSAlert()
        a.messageText = "Archer Dictation has been removed"
        a.informativeText = (error == nil ? "" : "The app itself is still there. Drag it from Applications to the Bin.\n\n") + "If you set the fn key to Do Nothing, you can change it back in Keyboard settings."
        a.runModal()
        // What macOS noted about its windows. macOS can write that file again, empty, a moment after the app has closed
        let noted = library.appendingPathComponent("Preferences/\(id).plist"), last = Process()
        try? fm.removeItem(at: noted)
        last.executableURL = URL(fileURLWithPath: "/bin/sh")
        last.arguments = ["-c", "for n in 1 2 3 4 5 6; do sleep 2; /bin/rm -f \"$0\"; done", noted.path]
        try? last.run()
        _exit(0)                                                       // out at once, so nothing is saved on the way
      }
    }
  }
}
