// Tests of the app's own parts: what's shown when, the download, the older version, moving. See parts.sh.
// Nothing outside the folder it's given is touched, and nothing is shown on screen.
import AppKit
import SwiftUI

let began = Date()
var good = 0, bad = 0
func check(_ what: String, _ yes: Bool, _ more: @autoclosure () -> String = "") { if yes { good += 1 } else { bad += 1; print("  WRONG  \(what) \(more())") } }
func wait(_ seconds: Double, until done: () -> Bool = { false }) { let end = Date().addingTimeInterval(seconds); while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
final class Pretend: UserDefaults { var d: [String: Bool] = [:]; override func bool(forKey k: String) -> Bool { d[k] ?? false }; override func set(_ v: Bool, forKey k: String) { d[k] = v } }

let fm = FileManager.default, args = CommandLine.arguments, folder = URL(fileURLWithPath: args[2])
func fresh(_ name: String) -> URL { let name = args.count > 4 ? name + args[4] : name; let u = folder.appendingPathComponent(name); try? fm.removeItem(at: u); try! fm.createDirectory(at: u, withIntermediateDirectories: true); return u }
func put(_ text: String, _ at: URL) { try! fm.createDirectory(at: at.deletingLastPathComponent(), withIntermediateDirectories: true); try! Data(text.utf8).write(to: at) }
func get(_ at: URL) -> String { (try? String(contentsOf: at, encoding: .utf8)) ?? "(nothing)" }

func steps() {
  let all = Facts(welcomed: true, oldVersion: false, accessibility: true, microphone: .yes, choseMic: true, fnTaken: false)
  check("all done goes to the last page", all.next == .tryIt)
  check("nothing done goes to the first", Facts().next == .welcome)
  func but(_ change: (inout Facts) -> Void) -> Step { var f = all; change(&f); return f.next }
  check("not welcomed", but { $0.welcomed = false } == .welcome); check("old version", but { $0.oldVersion = true } == .oldVersion)
  check("accessibility", but { $0.accessibility = false } == .accessibility); check("mic undecided", but { $0.microphone = .undecided } == .microphone)
  check("mic refused", but { $0.microphone = .no } == .microphone); check("mic choice", but { $0.choseMic = false } == .keepReady); check("fn", but { $0.fnTaken = true } == .talkKey)
  // Whatever's missing, doing what the page asks always moves you on, and never back
  for bits in 0..<96 {
    var f = Facts(welcomed: bits & 1 > 0, oldVersion: bits & 2 > 0, accessibility: bits & 4 > 0, microphone: [.yes, .no, .undecided][bits / 32], choseMic: bits & 8 > 0, fnTaken: bits & 16 > 0), last = -1, n = 0
    while f.next != .tryIt && n < 9 {
      check("moves on", f.next.rawValue > last, "\(f)"); last = f.next.rawValue; n += 1
      switch f.next { case .welcome: f.welcomed = true; case .oldVersion: f.oldVersion = false; case .accessibility: f.accessibility = true; case .microphone: f.microphone = .yes; case .keepReady: f.choseMic = true; case .talkKey: f.fnTaken = false; case .tryIt: break }
    }
    check("gets there", f.next == .tryIt)
  }
}

let ours = "-- >>> Archer Dictation\n-- don't change this\nhs.loadSpoon(\"ArcherDictation\")\nspoon.ArcherDictation:start()\n-- <<< Archer Dictation\n"
func oldVersion() {
  let mine = "require(\"hs.ipc\")\n\n-- windows\nhs.hotkey.bind({}, \"f5\", hs.reload)\n"
  check("only ours: loaded", OldVersion.isLoaded(by: ours)); check("only ours: nothing left", OldVersion.without(ours) == ""); check("only ours: does nothing else", !OldVersion.doesMore(ours))
  check("comments aren't more", !OldVersion.doesMore("-- my notes\n\n" + ours + "  -- end\n"))
  check("with yours: loaded", OldVersion.isLoaded(by: mine + ours)); check("with yours: yours stays exactly", OldVersion.without(mine + ours) == mine); check("ours first", OldVersion.without(ours + mine) == mine)
  check("in the middle", OldVersion.without(mine + ours + mine) == mine + mine); check("twice", OldVersion.without(ours + mine + ours) == mine); check("does more", OldVersion.doesMore(mine + ours))
  check("without ours: not loaded", !OldVersion.isLoaded(by: mine)); check("without ours: unchanged", OldVersion.without(mine) == mine); check("empty", !OldVersion.isLoaded(by: "") && OldVersion.without("") == "" && !OldVersion.doesMore(""))
  let byHand = "hs.loadSpoon('ArcherDictation')\n  spoon.ArcherDictation:start()\nhs.alert('hi')"
  check("added by hand: switched off, not lost", OldVersion.without(byHand) == "-- hs.loadSpoon('ArcherDictation')\n--   spoon.ArcherDictation:start()\nhs.alert('hi')", OldVersion.without(byHand))
  check("switched off counts as gone", !OldVersion.isLoaded(by: OldVersion.without(byHand))); check("half a block is safe", OldVersion.without("-- >>> Archer Dictation\nhs.alert('hi')\n") == "-- >>> Archer Dictation\nhs.alert('hi')\n")

  for linked in [false, true] {
    let home = fresh("home"), bin = fresh("bin"), config = home.appendingPathComponent(".hammerspoon/init.lua"), real = linked ? home.appendingPathComponent("dotfiles/init.lua") : config
    let base = home.appendingPathComponent("Library/Application Support/Archer Dictation")
    put(mine + ours, real)
    if linked { try! fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true); try! fm.createSymbolicLink(at: config, withDestinationURL: real) }
    put("x", home.appendingPathComponent(".hammerspoon/Spoons/ArcherDictation.spoon/init.lua")); put("x", home.appendingPathComponent(".hammerspoon/Spoons/Other.spoon/init.lua"))
    put("x", base.appendingPathComponent("bin/dictation-mic")); put("{\"key\":\"rightOption\"}", base.appendingPathComponent("settings.json")); put("NASA\n", base.appendingPathComponent("words.txt")); put("m", base.appendingPathComponent("models/model.bin"))
    let old = OldVersion(home: home, hammerspoon: "test.nothing", toBin: { try fm.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) })
    check("found", old.isThere && old.hammerspoonDoesMore)
    var said: String? = "never"; old.swap(binHammerspoon: true) { said = $0 }; wait(2) { said != "never" }
    check("swapped", said == nil && !old.isThere, said ?? ""); check("config", get(real) == mine, get(real)); check("still a link", !linked || (try? fm.destinationOfSymbolicLink(atPath: config.path)) != nil)
    check("in the bin", fm.fileExists(atPath: bin.appendingPathComponent("ArcherDictation.spoon/init.lua").path)); check("other spoons stay", fm.fileExists(atPath: home.appendingPathComponent(".hammerspoon/Spoons/Other.spoon/init.lua").path))
    check("its programs are gone", !fm.fileExists(atPath: base.appendingPathComponent("bin").path))
    check("yours stays", get(base.appendingPathComponent("words.txt")) == "NASA\n" && get(base.appendingPathComponent("settings.json")).contains("rightOption") && get(base.appendingPathComponent("models/model.bin")) == "m")
    said = "never"; old.swap(binHammerspoon: false) { said = $0 }; check("again does nothing", said == nil && get(real) == mine)
  }
  let nobody = OldVersion(home: fresh("home")); check("never had it", !nobody.isThere && !nobody.hammerspoonDoesMore)

  // A stand-in for Hammerspoon that's running: it's closed, and opened again only if it's used for something else
  let hammer = folder.appendingPathComponent("Hammer.app")
  func running() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: "test.archer.hammer").filter { !$0.isTerminated } }
  for more in [true, false] {
    let home = fresh("home"), bin = fresh("bin"), config = home.appendingPathComponent(".hammerspoon/init.lua")
    put((more ? mine : "") + ours, config)
    let how = NSWorkspace.OpenConfiguration(); how.activates = false; NSWorkspace.shared.openApplication(at: hammer, configuration: how) { _, _ in }
    wait(8) { !running().isEmpty }; guard let first = running().first else { return check("the stand-in opened", false) }
    wait(0.5)
    let old = OldVersion(home: home, hammerspoon: "test.archer.hammer", toBin: { try fm.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) })
    var said: String? = "never"; old.swap(binHammerspoon: true) { said = $0 }; wait(9) { said != "never" }
    check("closed it", said == nil && first.isTerminated); wait(3) { more && !running().isEmpty }
    check(more ? "opened again, for your other things" : "stays closed", running().isEmpty == !more); check(more ? "not in the bin" : "in the bin", fm.fileExists(atPath: bin.appendingPathComponent("Hammer.app").path) == !more)
    running().forEach { $0.forceTerminate() }; wait(3) { running().isEmpty }
  }
}

func notes() {
  check("noted in the app's own folder", (Saved.store as? NotesFile)?.file == App.folder.appendingPathComponent("app.json"))
  let f = fresh("notes").appendingPathComponent("Archer Dictation/app.json"), n = NotesFile(file: f); check("nothing noted yet", !n.bool(forKey: "welcomed"))
  n.set(true, forKey: "welcomed"); n.set(true, forKey: "finished"); n.set(false, forKey: "finished"); let later = NotesFile(file: f)
  check("still there later", later.bool(forKey: "welcomed") && !later.bool(forKey: "finished"))
  check("for your eyes only", (try? fm.attributesOfItem(atPath: f.deletingLastPathComponent().path)[.posixPermissions] as? Int) == 0o700)
  put("rubbish", f); check("a damaged one counts as empty", !n.bool(forKey: "welcomed")); n.set(true, forKey: "welcomed"); check("and is replaced", later.bool(forKey: "welcomed"))
  try? fm.removeItem(at: f.deletingLastPathComponent()); check("gone with the folder", !NotesFile(file: f).bool(forKey: "welcomed"))
}

func setup() {
  let pretend = Pretend(); Saved.store = pretend
  let home = fresh("home"), base = home.appendingPathComponent("Library/Application Support/Archer Dictation"), bin = fresh("bin")
  put(ours, home.appendingPathComponent(".hammerspoon/init.lua"))
  let model = SpeechModel(folder: base.appendingPathComponent("models"), name: "m.bin", size: 3, sha256: "2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881", from: "http://127.0.0.1:9/")   // SHA-256 of "x"
  let s = Setup(base: base, model: model, old: OldVersion(home: home, hammerspoon: "test.nothing", toBin: { try fm.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) }))
  check("new here", !s.isUpdate); s.look(); check("first page", s.step == .welcome)
  s.welcome(); check("on to the older version", s.step == .oldVersion && pretend.d["welcomed"] == true); check("the download has begun", model.state != .missing)
  s.swapOld(binHammerspoon: false); wait(3) { !s.swapping }; check("older version gone", s.step != .oldVersion && s.step != .welcome)
  func saved() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: base.appendingPathComponent("settings.json")))) as? [String: Any] ?? [:] }
  s.keepReady(false); check("mic choice saved", saved()["keepReady"] as? Bool == false && s.facts.choseMic)
  s.useRightOption(); check("key saved, and the choice before it kept", saved()["key"] as? String == "rightOption" && saved()["keepReady"] as? Bool == false && s.talkKey == "rightOption")
  s.keepReady(true); check("changed my mind", saved()["keepReady"] as? Bool == true && saved()["key"] as? String == "rightOption")
  check("folder is private", (try? fm.attributesOfItem(atPath: base.path)[.posixPermissions] as? Int) == 0o700)
  s.atLoginFirstTime(); check("opens at login", s.opensAtLogin); s.atLogin(false); s.atLoginFirstTime(); check("switched off stays off", !s.opensAtLogin)
  var back = 0; s.arrived = { back += 1 }
  s.facts = Facts(welcomed: true); s.sent = .accessibility; s.look(); check("nothing changed, nothing jumps in front", back == 0 && s.sent == .accessibility)
  model.stop()
}

func moving() {
  func app(_ at: URL, _ version: String) { put("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>\(version)</string></dict></plist>", at.appendingPathComponent("Contents/Info.plist")); put("program \(version)", at.appendingPathComponent("Contents/MacOS/Archer Dictation")) }
  let from = fresh("Downloads").appendingPathComponent("Archer Dictation.app"), to = fresh("Applications").appendingPathComponent("Archer Dictation.app")
  app(from, "2.0.10"); check("reads the version", Place.version(of: from) == "2.0.10" && Place.version(of: to) == nil)
  check("newer", Place.isNewer("2.0.10", than: "2.0.9") && Place.isNewer("2.1", than: "2.0.9") && !Place.isNewer("2.0.0", than: "2.0.0") && !Place.isNewer("1.1.1", than: "2.0.0"))
  let home = URL(fileURLWithPath: "/Users/someone")
  for (path, yes) in [("/Applications/Archer Dictation.app", true), ("/Applications/Tools/Archer Dictation.app", true), ("/Users/someone/Applications/Archer Dictation.app", true), ("/Users/someone/Downloads/Archer Dictation.app", false),
                      ("/private/var/folders/x/AppTranslocation/1/d/Archer Dictation.app", false), ("/Volumes/Applications/Archer Dictation.app", false), ("/ApplicationsOld/Archer Dictation.app", false)] { check("lives in \(path)", Place.isInstalled(URL(fileURLWithPath: path), home: home) == yes) }
  let mark = Process(); mark.executableURL = URL(fileURLWithPath: "/usr/bin/xattr"); mark.arguments = ["-w", "com.apple.quarantine", "0083;0;Safari;", from.appendingPathComponent("Contents/MacOS/Archer Dictation").path]; try! mark.run(); mark.waitUntilExit()
  _ = try? Place.install(from, at: to); check("moved", get(to.appendingPathComponent("Contents/MacOS/Archer Dictation")) == "program 2.0.10"); check("the first one stays", fm.fileExists(atPath: from.path))
  check("not marked as downloaded any more", getxattr(to.appendingPathComponent("Contents/MacOS/Archer Dictation").path, "com.apple.quarantine", nil, 0, 0, 0) < 0)
  app(from, "2.1.0"); _ = try? Place.install(from, at: to); check("replaced", Place.version(of: to) == "2.1.0"); check("no leftovers", (try? fm.contentsOfDirectory(atPath: to.deletingLastPathComponent().path)) == ["Archer Dictation.app"])
  func sign(_ u: URL) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); p.arguments = ["-f", "-s", "-", u.path]; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit() }
  try! fm.removeItem(at: to.appendingPathComponent("Contents/MacOS/Archer Dictation")); try! fm.copyItem(atPath: "/usr/bin/true", toPath: to.appendingPathComponent("Contents/MacOS/Archer Dictation").path)
  let words = to.appendingPathComponent("Contents/Resources/words.lua"); put("return 1", words); sign(to); check("in one piece", Place.isWhole(to)); check("the same version leaves it alone", !Place.replaces(to, with: "2.1.0") && !Place.replaces(to, with: "2.0.9"))
  check("a newer one replaces it", Place.replaces(to, with: "2.1.1")); put("return 2", words); check("notices a changed file", !Place.isWhole(to)); check("the same version replaces a damaged one", Place.replaces(to, with: "2.1.0"))
  put("return 1", words); check("fine again", Place.isWhole(to)); try! fm.removeItem(at: words); check("notices a missing file", !Place.isWhole(to) && Place.replaces(to, with: "2.1.0")); check("nothing there yet", Place.replaces(folder.appendingPathComponent("not there.app"), with: "2.1.0"))
  let built = URL(fileURLWithPath: "../build/app/Archer Dictation.app"); if fm.fileExists(atPath: built.path) { let t = Date(); check("the real app is in one piece", Place.isWhole(built)); check("and that's quick to tell", Date().timeIntervalSince(t) < 5) }
  var failed = false; do { _ = try Place.install(folder.appendingPathComponent("not there.app"), at: to) } catch { failed = true }
  check("a copy that fails leaves the old one alone", failed && Place.version(of: to) == "2.1.0" && (try? fm.contentsOfDirectory(atPath: to.deletingLastPathComponent().path)) == ["Archer Dictation.app"])
}

/// Says there's no internet the first few times
final class NoInternet: URLProtocol {
  static var times = 0
  override class func canInit(with request: URLRequest) -> Bool { times > 0 }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() { Self.times -= 1; client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
  override func stopLoading() {}
}

func download() {
  let server = Process(), out = Pipe(); server.executableURL = URL(fileURLWithPath: "/usr/bin/env"); server.arguments = ["python3", "-I", args[3]]
  (server.standardInput, server.standardOutput) = (Pipe(), out); try! server.run(); defer { server.terminate() }     // and it stops by itself if this does
  let said = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).split(whereSeparator: { " \n".contains($0) }).map(String.init)
  let port = said[0], size = Int64(said[1])!, sum = said[2]
  func make(_ how: String, _ at: URL, size: Int64 = size, pauses: [Double] = [0.05, 0.05, 0.05, 0.05, 0.05], patience: Double = 1.5, through: [AnyClass]? = nil) -> SpeechModel { SpeechModel(folder: at, name: "model.bin", size: size, sha256: sum, from: "http://127.0.0.1:\(port)/\(how)/", pauses: pauses, patience: patience, through: through) }
  func finish(_ m: SpeechModel, _ seconds: Double = 40) -> SpeechModel.State { m.fetch(); wait(seconds) { if case .failed = m.state { return true }; return m.state == .ready }; return m.state }
  func whole(_ at: URL) -> Bool { let d = try? Data(contentsOf: at.appendingPathComponent("model.bin")); return d.map { Int64($0.count) == size } ?? false && !fm.fileExists(atPath: at.appendingPathComponent("model.bin.part").path) }
  func why(_ s: SpeechModel.State) -> String { if case .failed(let w) = s { return w }; return "\(s)" }
  for how in ["plain", "cut", "norange", "moved", "busy", "wrongrange", "stuck"] {
    let at = fresh("models-\(how)"), m = make(how, at), end = finish(m); check("\(how): arrives whole", end == .ready && whole(at), why(end)); check("\(how): known next time", make("gone", at).state == .ready)
  }
  for (how, says) in [("damaged", "damaged"), ("page", "sign-in page"), ("gone", "404")] {
    let at = fresh("models-\(how)"), end = finish(make(how, at)); check("\(how): says why", why(end).contains(says), why(end)); check("\(how): isn't used", !fm.fileExists(atPath: at.appendingPathComponent("model.bin").path))
    let again = make("plain", at); check("\(how): try again works", finish(again) == .ready && whole(at), why(again.state))
  }
  // Try again on the same one, after it gave up
  do { let at = fresh("models-again"), m = make("page", at); _ = finish(m); check("gave up", why(m.state).contains("sign-in")); let end = finish(m); check("and again", why(end).contains("sign-in")) }
  // Quit half-way, and carry on the next time
  do {
    let at = fresh("models-quit"), part = at.appendingPathComponent("model.bin.part"), m = make("slow", at); m.fetch(); wait(20) { if case .fetching(let n) = m.state { return n > 1_000_000 }; return false }
    m.stop(); wait(0.3); let had = (try? fm.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0; check("something was kept", had >= 1_000_000 && had < size, "\(had)")
    let end = finish(make("plain", at)); check("carries on", end == .ready && whole(at), why(end))
    let log = (try? String(contentsOf: URL(string: "http://127.0.0.1:\(port)/log")!, encoding: .utf8)) ?? ""; check("from where it was", log.contains("plain bytes=\(had)-"), log)
  }
  do { let at = fresh("models-big"); try! Data(count: Int(size) + 5).write(to: at.appendingPathComponent("model.bin.part")); check("too much of it: starts over", finish(make("plain", at)) == .ready && whole(at)) }
  do { let at = fresh("models-bad"); try! Data(count: Int(size)).write(to: at.appendingPathComponent("model.bin.part")); let m = make("plain", at); check("all there but wrong", why(finish(m)).contains("damaged")); check("then right", finish(m) == .ready && whole(at)) }
  do { let at = fresh("models-short"); try! Data(count: 12).write(to: at.appendingPathComponent("model.bin")); let m = make("plain", at); check("a short file isn't the model", m.state == .missing); check("and is replaced", finish(m) == .ready && whole(at)) }
  do { let at = fresh("models-locked"); try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: at.path); check("can't save", why(finish(make("plain", at))).hasPrefix("Couldn't save")); try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: at.path) }
  check("no room", why(finish(make("plain", fresh("models-room"), size: 1 << 50))).contains("enough space"))
  do {      // no internet for longer than it would keep trying a site that doesn't answer
    NoInternet.times = 8; let at = fresh("models-offline"), m = make("plain", at, through: [NoInternet.self]); m.fetch(); wait(20) { m.state == .offline }; check("no internet: says so", m.state == .offline)
    wait(40) { m.state == .ready }; check("no internet: carries on by itself once it's back", m.state == .ready && whole(at), why(m.state))
  }
  do { let at = fresh("models-nobody"), m = SpeechModel(folder: at, name: "model.bin", size: size, sha256: sum, from: "http://127.0.0.1:9/", pauses: [0.05, 0.05]); let end = finish(m); check("nobody answers", why(end).hasPrefix("The download stopped"), why(end)) }
}

setbuf(stdout, nil)
switch args[1] {
case "logic": steps(); moving(); notes(); setup(); oldVersion()
case "download": download()
case "pictures": pictures()
case "whole": whole(String(args.first { $0.hasPrefix("what=") }!.dropFirst(5)))
default: fatalError()
}
print("\(args[1]): \(good) right, \(bad) wrong, \(Int(Date().timeIntervalSince(began))) s"); exit(bad == 0 ? 0 : 1)
