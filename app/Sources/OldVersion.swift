// Up to 1.1, dictation ran inside another app, Hammerspoon. Both would answer the talk key, so the
// older one is taken out of Hammerspoon first. Your words, corrections and settings are shared, and stay.

import AppKit

struct OldVersion {
  var home = FileManager.default.homeDirectoryForCurrentUser
  var hammerspoon = "org.hammerspoon.Hammerspoon"
  var toBin: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
  var config: URL { home.appendingPathComponent(".hammerspoon/init.lua").resolvingSymlinksInPath() }
  var spoon: URL { home.appendingPathComponent(".hammerspoon/Spoons/ArcherDictation.spoon") }
  var programs: URL { home.appendingPathComponent("Library/Application Support/Archer Dictation/bin") }

  static let begins = "-- >>> Archer Dictation", ends = "-- <<< Archer Dictation"

  private static func code(_ line: String) -> String { line.trimmingCharacters(in: .whitespaces) }
  private static func loadsIt(_ line: String) -> Bool { !code(line).hasPrefix("--") && line.contains("ArcherDictation") }

  /// Does Hammerspoon start it?
  static func isLoaded(by config: String) -> Bool { config.components(separatedBy: "\n").contains(where: loadsIt) }

  /// The same settings without the lines that start it. Everything else stays exactly as it was.
  static func without(_ config: String) -> String {
    var lines = config.components(separatedBy: "\n")
    while let from = lines.firstIndex(where: { code($0) == begins }), let to = lines[from...].firstIndex(where: { code($0) == ends }) {
      lines.removeSubrange(from...to)
    }
    return lines.map { loadsIt($0) ? "-- " + $0 : $0 }.joined(separator: "\n")
  }

  /// Is Hammerspoon set up to do anything besides?
  static func doesMore(_ config: String) -> Bool {
    without(config).components(separatedBy: "\n").contains { !code($0).isEmpty && !code($0).hasPrefix("--") }
  }

  private var text: String? { try? String(contentsOf: config, encoding: .utf8) }
  var isThere: Bool { text.map(Self.isLoaded) ?? false }
  var hammerspoonDoesMore: Bool { text.map(Self.doesMore) ?? false }

  func takeOut() throws {
    let fm = FileManager.default
    if let text, Self.without(text) != text { try Data(Self.without(text).utf8).write(to: config, options: .atomic) }
    if fm.fileExists(atPath: spoon.path) { try toBin(spoon) }
    try? fm.removeItem(at: programs)                 // its own copies of the programs. This app has them inside
  }

  /// Takes it out, then quits Hammerspoon so the older version stops. Hammerspoon opens again if you use it for more.
  func swap(binHammerspoon: Bool, done: @escaping (String?) -> Void) {
    let more = hammerspoonDoesMore, app = NSRunningApplication.runningApplications(withBundleIdentifier: hammerspoon).first
    let place = app?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: hammerspoon)
    do { try takeOut() } catch { return done("Couldn't take the older version out: \(error.localizedDescription)") }
    func closed() {
      if let place, more, app != nil {
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false
        NSWorkspace.shared.openApplication(at: place, configuration: how)
      } else if let place, !more, binHammerspoon { try? toBin(place) }
      done(nil)
    }
    guard let app else { return closed() }
    app.terminate()
    var waited = 0.0
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
      waited += 0.1
      if app.isTerminated { timer.invalidate(); closed() } else if waited > 5 { app.forceTerminate(); waited = 0 }
    }
  }
}
