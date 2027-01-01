// The whole app, from its first window to quitting, one opening of it at a time. Its windows are off-screen, and the
// keyboard, the text box, the microphone and what macOS allows are pretend. The rest is real: windows, Lua, speech engine.
import AppKit

/// Remembers things in a file, the way the real one does between one opening and the next
final class Kept: UserDefaults {
  let file: URL
  init(_ file: URL) { self.file = file; super.init(suiteName: nil)! }
  var all: [String: Bool] { (try? JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: file))) ?? [:] }
  override func bool(forKey k: String) -> Bool { all[k] ?? false }
  override func set(_ v: Bool, forKey k: String) { var a = all; a[k] = v; try! JSONEncoder().encode(a).write(to: file) }
}

func whole(_ opening: String) -> Never {
  let base = folder.appendingPathComponent("Library/Application Support/Archer Dictation"), tests = URL(fileURLWithPath: args[4]), voice = folder.appendingPathComponent("hello.wav")
  var mayType = false, mic = Allowed.undecided, asked = 0, opened: [String] = [], shown = 0
  Saved.store = Kept(folder.appendingPathComponent("saved.json"))
  Mac.mayType = { mayType }; Mac.askToType = { asked += 1 }; Mac.microphone = { mic }; Mac.askForMicrophone = { done in asked += 1; mic = .yes; DispatchQueue.main.async(execute: done) }
  Mac.open = { opened.append($0.absoluteString) }
  Mac.show = { w in shown += 1; w.setFrameOrigin(NSPoint(x: -9000, y: -9000)); w.orderBack(nil) }
  Program.helpers = URL(fileURLWithPath: args[3]); Program.lua = tests.appendingPathComponent("whole")
  NSApplication.shared.setActivationPolicy(.prohibited)

  let app = App(); app.base = base; app.settle = { true }; var reopened = 0; app.reopen = { reopened += 1 }; app.pace = 0.2
  var model = SpeechModel(folder: base.appendingPathComponent("models"))
  if args.count > 6 { model = SpeechModel(folder: base.appendingPathComponent("models"), name: "model.bin", size: Int64(args[6])!, sha256: args[7], from: args[5], pauses: [0.1, 0.1, 0.1]) }
  app.setup = Setup(base: base, model: model, old: OldVersion(home: folder, hammerspoon: "test.nothing"))
  NSApplication.shared.delegate = app

  @MainActor func wait(_ seconds: Double, until done: () -> Bool = { false }) async { let end = Date().addingTimeInterval(seconds); while Date() < end && !done() { try? await Task.sleep(nanoseconds: 20_000_000) } }
  @MainActor func at(_ step: Step) async { await wait(30) { app.setup.step == step }; check("\(opening): gets to \(step)", app.setup.step == step, "but it's at \(app.setup.step)") }
  /// It should be gone in a moment. Everything found so far is told first.
  @MainActor func ends(_ what: String, _ how: () -> Void) async { print("\(opening): \(good) right, \(bad) wrong"); how(); await wait(5); print("  WRONG  \(opening): \(what) doesn't end it"); exit(1) }
  @MainActor func dictate() async -> String {
    let file = ProcessInfo.processInfo.environment["PLAY"]!
    Program.call("press"); await wait(0.3); try! fm.copyItem(atPath: voice.path, toPath: file + ".tmp"); rename(file + ".tmp", file)
    await wait(2.6); Program.call("release"); var heard = ""
    await wait(40) { heard = Program.call("typed") as? String ?? ""; return heard != "" }; return heard
  }
  func right(_ heard: String) -> Bool { heard.lowercased().contains("coffee at nine") || heard.lowercased().contains("coffee at 9") }
  func settingsFile() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: base.appendingPathComponent("settings.json")))) as? [String: Any] ?? [:] }

  Task { @MainActor in
    await wait(0.6)
    let s = app.setup
    switch opening {
    case "halfway":           // a new Mac: the first few steps, and then you close the window
      check("the window is there", app.setupWindow != nil && shown == 1); check("first page", s.step == .welcome); s.welcome(); await at(.accessibility)
      s.openAccessibility(); check("opens the right setting", asked == 1 && opened.last?.contains("Privacy_Accessibility") == true && s.sent == .accessibility)
      let before = shown; mayType = true; await at(.microphone); check("comes back in front", shown == before + 1); check("the note about waiting is gone", s.sent == nil)
      s.askMicrophone(); await at(.keepReady); check("still downloading", { if case .fetching = s.model.state { return true }; return false }(), "\(s.model.state)")
      check("nothing has started yet", !Program.isRunning); await ends("closing the window half-way") { app.setupWindow!.close() }

    case "again":             // and the next time
      mayType = true; mic = .yes; await at(.keepReady); await wait(30) { s.model.state == .ready }; check("the download carried on by itself", s.model.state == .ready, "\(s.model.state)")
      s.keepReady(false); await at(.tryIt); await wait(30) { Program.isRunning }; check("it starts", Program.isRunning); check("your choice reached the program", (Program.call("settings") as? [String: Any])?["keepReady"] as? Bool == false)
      check("opens at login", LoginItem.isOn && s.opensAtLogin); await ends("Quit") { app.quit() }

    case "first":             // the model's here: try it, close the window, look at the settings
      mayType = true; mic = .yes; s.welcome(); await at(.keepReady); s.keepReady(true); await at(.tryIt)
      await wait(80) { s.engineReady }; check("the engine gets ready", s.engineReady && Program.isRunning); check("nothing typed yet", s.typed == 0)
      let heard = await dictate(); check("your first words", right(heard), "“\(heard)”"); await wait(30) { s.typed == 1 }; check("the page notices", s.typed == 1)
      app.setupWindow!.close(); await wait(1); check("closing it leaves dictation running", Program.isRunning && app.setupWindow == nil && Saved.store.bool(forKey: "finished"))
      let more = await dictate(); check("still works", right(more), "“\(more)”")
      _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false); await wait(0.4); let t = app.settings
      check("opening it again shows the settings", app.settingsWindow?.isVisible == true && t.page == "general" && t.keepReady && !t.history && t.key == "fn")
      t.words = "Quillon\nBlue Mountains"; t.saveWords(); let words = get(base.appendingPathComponent("words.txt")); check("words are saved", words.hasSuffix("\nQuillon\nBlue Mountains\n") && words.hasPrefix("#"), words)
      t.wrong = "quillan"; t.right = "Quillon"; t.teach(); check("a correction is added", t.corrections.map(\.right) == ["Quillon"] && t.wrong == ""); t.forget(t.corrections[0]); check("and forgotten", t.corrections.isEmpty)
      t.set("history", true); check("a setting is kept", t.history && settingsFile()["history"] as? Bool == true); t.set("history", false)
      app.openSettings("words"); await wait(0.3); check("the menu opens the right page", t.page == "words" && t.words == "Quillon\nBlue Mountains\n", t.words)
      t.words = "Quillon"; app.settingsWindow!.close(); await wait(0.3); check("closing the window saves too", get(base.appendingPathComponent("words.txt")).hasSuffix("\nQuillon\n")); check("and dictation goes on", Program.isRunning)
      await ends("Quit") { app.quit() }

    case "login":             // every day after that
      mayType = true; mic = .yes; await wait(30) { Program.isRunning }; check("starts by itself", Program.isRunning); check("without a window", app.setupWindow == nil && shown == 0)
      await wait(80) { (Program.call("status") as? [String: Any])?["engineReady"] as? Bool == true }; let heard = await dictate(); check("works", right(heard), "“\(heard)”")
      await ends("shutting down") { NSApp.terminate(nil) }

    case "late":              // just after logging in, macOS doesn't know yet that it's allowed
      mic = .yes; await wait(1.2); check("doesn't ask straight away", app.setupWindow == nil && !Program.isRunning); mayType = true; await wait(30) { Program.isRunning }; check("starts once it knows", Program.isRunning && app.setupWindow == nil)
      await ends("Quit") { app.quit() }

    case "revoked":           // Accessibility was switched off in System Settings
      mic = .yes; await wait(30) { app.setupWindow != nil }; check("the window comes back", app.setupWindow != nil && s.step == .accessibility && !Program.isRunning, "\(s.step)")
      mayType = true; await at(.tryIt); await wait(30) { Program.isRunning }; check("and it starts", Program.isRunning); app.setupWindow!.close(); await wait(0.5); check("goes on without the window", Program.isRunning); await ends("Quit") { app.quit() }

    case "early":             // you close the window while the speech model is still on its way
      mayType = true; mic = .yes; s.welcome(); await at(.keepReady); s.keepReady(false); await at(.tryIt); check("still downloading", s.model.isComing, "\(s.model.state)")
      app.setupWindow!.close(); await wait(0.5); check("the app stays", app.setupWindow == nil && !Program.isRunning && Saved.store.bool(forKey: "finished"))
      _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false); check("opening it shows how far it is", app.setupWindow != nil && s.model.isComing); app.setupWindow!.close()
      await wait(32) { Program.isRunning }; check("dictation starts by itself", Program.isRunning && app.setupWindow == nil); await wait(0.5); await ends("Quit") { app.quit() }

    case "fails":             // the same, but it stops half-way
      mayType = true; mic = .yes; s.welcome(); await at(.keepReady); s.keepReady(false); await at(.tryIt); app.setupWindow?.close()
      await wait(30) { app.setupWindow != nil }; check("the window comes back to say so", app.setupWindow != nil && !s.model.isComing && s.model.state != .ready, "\(s.model.state)"); await ends("closing it") { app.setupWindow!.close() }

    case "off":               // Accessibility is switched off while it's running
      mayType = true; mic = .yes; await wait(30) { Program.isRunning }; await wait(1); check("nothing wrong yet", reopened == 0 && Program.isRunning)
      mayType = false; await wait(0.45); check("doesn't panic", reopened == 0); await wait(30) { reopened > 0 }; check("starts afresh, so it can ask", reopened == 1); await wait(1); check("once", reopened == 1); await ends("Quit") { NSApp.terminate(nil) }

    case "lost":              // the speech model has been thrown away
      mayType = true; mic = .yes; await wait(30) { app.setupWindow != nil }; check("the window offers the download", s.step == .tryIt && s.model.state == .missing && !Program.isRunning, "\(s.step) \(s.model.state)")
      await ends("closing it") { app.setupWindow!.close() }

    case "idle":              // for measuring: running, and nobody says anything for a while
      mayType = true; mic = .yes; app.pace = 5; await wait(30) { Program.isRunning }; try? await Task.sleep(nanoseconds: 45_000_000_000); await ends("Quit") { app.quit() }

    case "killed":            // force quit: its helper programs have to go by themselves
      mayType = true; mic = .yes; await wait(30) { Program.isRunning }; await wait(30) { ((Program.call("status") as? [String: Any])?["mic"] as? String ?? "") != "" }; check("the mic is open", (Program.call("status") as? [String: Any])?["mic"] as? String != "")
      print("\(opening): \(good) right, \(bad) wrong"); kill(getpid(), SIGKILL)
    default: fatalError()
    }
  }
  NSApplication.shared.run(); exit(3)
}
