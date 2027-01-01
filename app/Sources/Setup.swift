// Getting it ready the first time, one thing at a time. Which page you see depends only on what's still
// missing, so quitting half-way, or macOS wanting the app opened again, never sends you back to the start.

import AVFoundation
import Combine
import ServiceManagement
import SwiftUI

enum Step: Int, CaseIterable { case welcome, oldVersion, accessibility, microphone, keepReady, talkKey, tryIt }
enum Allowed { case yes, no, undecided }

struct Facts: Equatable {
  var welcomed = false            // you've pressed the button on the first page
  var oldVersion = false          // the one in Hammerspoon still answers the key
  var accessibility = false
  var microphone = Allowed.undecided
  var choseMic = false            // whether the mic stays ready
  var fnTaken = false             // macOS does something of its own with fn, and that's still the talk key

  var next: Step {
    if !welcomed { return .welcome }
    if oldVersion { return .oldVersion }
    if !accessibility { return .accessibility }
    if microphone != .yes { return .microphone }
    if !choseMic { return .keepReady }
    if fnTaken { return .talkKey }
    return .tryIt
  }
}

/// What only macOS can tell us or do for us. The tests have answers of their own.
enum Mac {
  static var mayType: () -> Bool = { AXIsProcessTrusted() }
  static var askToType: () -> Void = { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }     // puts the app in the list
  static var microphone: () -> Allowed = {
    switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: return .yes; case .notDetermined: return .undecided; default: return .no }
  }
  static var askForMicrophone: (@escaping () -> Void) -> Void = { done in AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: done) } }
  static var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
  /// While a window is open the app is in the Dock, so you can find your way back to it. Otherwise only in the menu bar.
  static var show: (NSWindow) -> Void = { w in
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    w.orderFrontRegardless()
  }
}

final class Setup: ObservableObject {
  @Published var facts = Facts()
  @Published var sent: Step?                  // you've been sent to System Settings from this page
  @Published var swapping = false
  @Published var problem: String?
  @Published var talkKey = "fn"
  @Published var tried = ""
  @Published var typed = 0
  @Published var engineReady = false
  @Published var opensAtLogin = false
  let model: SpeechModel, old: OldVersion, base: URL
  let isUpdate: Bool                          // you had an earlier version: words, corrections and all
  var start: () -> Void = {}                  // everything's allowed and here: run the program
  var arrived: () -> Void = {}                // you did it in System Settings: bring the window back in front
  var trouble: () -> Void = {}                // the download has stopped, and you may have closed the window
  private var timer: Timer?, watching: AnyCancellable?, beats = 0, leaveFn = false

  var step: Step { facts.next }
  static let macOS27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
  static let accessibilityName = macOS27 ? "Device Control and Data Access" : "Accessibility"

  init(base: URL, model: SpeechModel, old: OldVersion = OldVersion()) {
    (self.base, self.model, self.old) = (base, model, old)
    isUpdate = FileManager.default.fileExists(atPath: base.appendingPathComponent("settings.json").path)
    watching = model.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
  }

  // ---------------------------------------------------------------- what's true right now

  func look() {
    var f = facts
    f.welcomed = Saved.store.bool(forKey: "welcomed")
    if !swapping { f.oldVersion = old.isThere }
    f.accessibility = Mac.mayType()
    let mic = Mac.microphone()
    if !(mic == .no && f.microphone == .yes) { f.microphone = mic }      // the helper may have found it's allowed after all
    let saved = settings
    f.choseMic = saved["keepReady"] != nil
    talkKey = saved["key"] as? String ?? "fn"
    become(f)
  }

  private func become(_ new: Facts) {
    if new == facts { return }
    let moved = new.next != facts.next, back = moved && sent != nil
    facts = new
    if moved { sent = nil; problem = nil }
    if back { arrived() }
  }

  func watch() {
    look()
    checkFn()
    // You've said yes to the download, and it hadn't finished when the app was closed. If it's gone missing since, ask again
    if facts.welcomed && model.state == .missing && (model.begun || !Saved.store.bool(forKey: "finished")) { model.fetch() }
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.beat() }
    RunLoop.main.add(timer!, forMode: .common)
  }
  func stopWatching() { timer?.invalidate(); timer = nil }

  private func beat() {
    beats += 1
    look()
    if step == .talkKey && beats % 2 == 0 { checkFn() }
    if facts.microphone == .no && sent == .microphone && beats % 4 == 0 { askHelper() }
    if step == .tryIt {
      if model.state == .ready { start() } else if case .failed = model.state { trouble() }
      if let now = Program.call("status") as? [String: Any] {
        typed = now["typed"] as? Int ?? 0
        engineReady = now["engineReady"] as? Bool ?? false
      }
    }
  }

  /// Runs one of the Mac's own tools and hands over what it says.
  static func run(_ path: String, _ arguments: [String], _ done: @escaping (String) -> Void) {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
    DispatchQueue.global().async {
      var text = ""
      if (try? p.run()) != nil { text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit() }
      DispatchQueue.main.async { done(text) }
    }
  }

  // What does macOS do when fn is pressed? 0 is nothing. Never chosen: a keyboard with a globe on that key opens something.
  static func fnIsTaken(_ done: @escaping (Bool) -> Void) {
    run("/bin/sh", ["-c", "/usr/bin/defaults read com.apple.HIToolbox AppleFnUsageType 2>/dev/null || /usr/sbin/ioreg -r -d1 -w0 -k SupportsGlobeKey"]) { said in
      let chosen = Int(said.trimmingCharacters(in: .whitespacesAndNewlines))
      done(chosen.map { $0 != 0 } ?? said.contains("\"SupportsGlobeKey\" = Yes"))
    }
  }
  private func checkFn() {
    Self.fnIsTaken { [weak self] taken in
      guard let self else { return }
      var f = self.facts
      f.fnTaken = taken && self.talkKey == "fn" && !self.leaveFn
      self.become(f)
    }
  }

  // Switched on in System Settings, this app only hears about it once it's opened again. A new helper knows at once.
  private func askHelper() {
    Self.run(Program.helpers.appendingPathComponent("dictation-mic").path, ["--allowed"]) { [weak self] said in
      if said.hasPrefix("yes"), let self { var f = self.facts; f.microphone = .yes; self.become(f) }
    }
  }

  // ---------------------------------------------------------------- what the buttons do

  func welcome() {
    Saved.store.set(true, forKey: "welcomed")
    makeFolder()
    if model.state != .ready { model.fetch() }
    look()
  }

  func swapOld(binHammerspoon: Bool) {
    swapping = true
    old.swap(binHammerspoon: binHammerspoon) { [weak self] problem in
      self?.swapping = false
      self?.problem = problem
      self?.look()
    }
  }

  func openAccessibility() {
    Mac.askToType()
    open("com.apple.preference.security?Privacy_Accessibility", from: .accessibility)
  }

  func askMicrophone() {
    if facts.microphone == .undecided { Mac.askForMicrophone { self.look() } }
    else { open("com.apple.preference.security?Privacy_Microphone", from: .microphone) }
  }

  func openKeyboard() { open("com.apple.Keyboard-Settings.extension", from: .talkKey) }

  private func open(_ page: String, from: Step) {
    sent = from
    if let url = URL(string: "x-apple.systempreferences:" + page) { Mac.open(url) }
  }

  func keepReady(_ yes: Bool) { save("keepReady", yes) }
  func useRightOption() { save("key", "rightOption"); checkFn() }
  func leaveFnAsItIs() { leaveFn = true; facts.fnTaken = false }

  // Before the program runs, its settings are written here. After that it looks after them itself.
  private var file: URL { base.appendingPathComponent("settings.json") }
  private func makeFolder() {                 // yours alone: other people on this Mac can't look in it
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
  }
  private var settings: [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:] }
  private func save(_ what: String, _ value: Any) {
    if Program.isRunning { Program.call("set", what, value) } else {
      var all = settings
      all[what] = value
      makeFolder()
      do { try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic) }
      catch { problem = "Couldn't save that: \(error.localizedDescription)" }
    }
    look()
  }

  // ---------------------------------------------------------------- opening at login

  func atLogin(_ yes: Bool) {
    problem = LoginItem.set(yes)
    opensAtLogin = LoginItem.isOn
  }
  /// The first time you get to the last page it's switched on. After that it's up to you.
  func atLoginFirstTime() {
    if Saved.store.bool(forKey: "askedLogin") { opensAtLogin = LoginItem.isOn } else { Saved.store.set(true, forKey: "askedLogin"); atLogin(true) }
  }
}

/// How far you've got. The settings of dictation itself are in a file of their own. Not in macOS's own settings: it keeps those in
/// memory for a while after the app has been removed, and then the first page was skipped when you put it back.
enum Saved { static var store: Notes = NotesFile(file: App.folder.appendingPathComponent("app.json")) }

protocol Notes { func bool(forKey: String) -> Bool; func set(_ value: Bool, forKey: String) }
extension UserDefaults: Notes {}

struct NotesFile: Notes {
  let file: URL
  private var all: [String: Bool] { (try? JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: file))) ?? [:] }
  func bool(forKey key: String) -> Bool { all[key] ?? false }
  func set(_ value: Bool, forKey key: String) {
    var now = all
    now[key] = value
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? JSONEncoder().encode(now).write(to: file, options: .atomic)
  }
}

enum LoginItem {
#if TESTING
  static var isOn = false
  static func set(_ yes: Bool) -> String? { isOn = yes; return nil }
#else
  static var isOn: Bool { SMAppService.mainApp.status == .enabled }
  static func set(_ yes: Bool) -> String? {
    do { if yes { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
      return yes == isOn ? nil : "macOS didn't change that. You can do it yourself in System Settings > General > Login Items."
    }
    return nil
  }
#endif
}

/// The dictation program itself, which is written in Lua. See hs.h.
enum Program {
  static var isRunning = false
  static var helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
  static var lua = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Lua")
  static func open(_ base: URL, _ host: HSHost) -> Bool { hs_open(lua.path, ["name": "Archer Dictation", "base": base.path, "programs": helpers.path], host) }
  @discardableResult static func call(_ name: String, _ arguments: Any...) -> Any? { isRunning ? hs_call(name, arguments) : nil }
}
