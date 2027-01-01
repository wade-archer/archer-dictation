// A picture of every page of both windows, without opening them.
import AppKit
import SwiftUI

/// Keeps a window where the test puts it: beyond the edge of every screen, where macOS draws it but nobody sees it.
extension NSWindow {
  @objc func stayPut(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
  /// What macOS itself made of it. The pictures a view takes of itself leave the glass buttons and switches blank.
  var photo: CGImage? {
    typealias Take = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let take = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
    return unsafeBitCast(take, to: Take.self)(.null, 8, UInt32(windowNumber), 9)?.takeRetainedValue()       // only this window, without its shadow, in full detail
  }
}

func pictures() {
  NSApplication.shared.setActivationPolicy(.accessory)
  NSApp.applicationIconImage = NSImage(contentsOfFile: args[3])
  Saved.store = Pretend()
  method_exchangeImplementations(class_getInstanceMethod(NSWindow.self, #selector(NSWindow.constrainFrameRect(_:to:)))!, class_getInstanceMethod(NSWindow.self, #selector(NSWindow.stayPut(_:to:)))!)
  let mine = args.count > 4 ? Int(args[4])! : 0; var n = 0         // three of these run side by side, and share the work
  func photograph(_ name: String, _ view: some View, setup: Bool, dark: Bool) {
    n += 1; if args.count > 4 && n % 3 != mine { return }
    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let app = App(), w = app.window("Archer Dictation", view, dark: setup)      // the very window the app opens
    w.collectionBehavior = [.transient, .ignoresCycle]; w.animationBehavior = .none; w.setFrameOrigin(NSPoint(x: -9000, y: -9000)); w.orderFrontRegardless(); wait(1)
    let photo = w.photo; check(name, (photo?.width ?? 0) >= 540 && NSScreen.screens.allSatisfy { !$0.frame.intersects(w.frame) }, "\(String(describing: photo)) \(w.frame)"); w.contentView = nil; w.close()
    if let photo { try! NSBitmapImageRep(cgImage: photo).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png")) }
  }
  func page(_ name: String, _ facts: Facts, _ model: SpeechModel.State = .fetching(231_000_000), home: String? = nil, _ change: (Setup) -> Void = { _ in }) {
    let at = fresh("home-\(name)"); if let home { put(home, at.appendingPathComponent(".hammerspoon/init.lua")) }
    let m = SpeechModel(folder: at.appendingPathComponent("models")), s = Setup(base: at, model: m, old: OldVersion(home: at, hammerspoon: "test.nothing"))
    m.pretend(model); s.facts = facts; change(s); photograph(name, SetupView(setup: s, finish: {}), setup: true, dark: false); try? fm.removeItem(at: at)
  }
  let all = Facts(welcomed: true, oldVersion: false, accessibility: true, microphone: .yes, choseMic: true, fnTaken: false)
  func but(_ change: (inout Facts) -> Void) -> Facts { var f = all; change(&f); return f }
  page("1-welcome", Facts(), .missing); page("1-welcome-kept", Facts(), .ready)
  page("2-older", but { $0.oldVersion = true }, home: ours); page("2-older-more", but { $0.oldVersion = true }, .ready, home: "require('hs.ipc')\n" + ours) { $0.swapping = true }
  page("3-typing", but { $0.accessibility = false }); page("3-typing-waiting", but { $0.accessibility = false }, .offline) { $0.sent = .accessibility }
  page("4-mic", but { $0.microphone = .undecided }); page("4-mic-refused", but { $0.microphone = .no }, .checking) { $0.sent = .microphone }
  page("5-ready", but { $0.choseMic = false }); page("6-fn", but { $0.fnTaken = true }, .ready) { $0.sent = .talkKey }
  page("7-nearly", all); page("7-failed", all, .failed("This network answered with something else. If your Wi-Fi has a sign-in page, sign in first."))
  page("7-warming", all, .ready); page("7-try", all, .ready) { $0.engineReady = true }
  page("7-done", all, .ready) { $0.engineReady = true; $0.typed = 1; $0.tried = "Hey Sam, are you still right for Saturday? I'll bring the coffees." }
  for dark in [false, true] {
    for tab in ["general", "words", "corrections", "about"] {
      let s = Settings(); s.page = tab; s.words = "NASA\nByron Bay\nArcher Works\n"; s.history = !dark; s.fnTaken = dark; s.atLogin = true; s.keepReady = true
      s.corrections = [Correction(wrong: "Jon", right: "John", hint: true), Correction(wrong: "Quillan", right: "Quillon", hint: false), Correction(wrong: "archer words", right: "Archer Works", hint: false)]
      photograph("settings-\(tab)-\(dark ? "dark" : "light")", SettingsView(settings: s, version: "2.0.0", remove: {}), setup: false, dark: dark)
    }
  }
}
