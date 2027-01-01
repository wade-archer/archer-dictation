// The settings window: how it behaves, your words, what it has learned, and taking it off your Mac.

import SwiftUI

struct Correction: Identifiable, Equatable { var id: String { wrong }; let wrong: String, right: String, hint: Bool }

final class Settings: ObservableObject {
  @Published var page = "general"
  @Published var key = "fn"
  @Published var keepReady = true
  @Published var history = false
  @Published var atLogin = false
  @Published var words = ""
  @Published var corrections: [Correction] = []
  @Published var wrong = ""
  @Published var right = ""
  @Published var problem: String?
  @Published var fnTaken = false
  private var savedWords = ""

  func load() {
    let s = Program.call("settings") as? [String: Any] ?? [:]
    key = s["key"] as? String ?? "fn"
    keepReady = s["keepReady"] as? Bool ?? true
    history = s["history"] as? Bool ?? false
    atLogin = LoginItem.isOn
    if words == savedWords { savedWords = Program.call("words") as? String ?? ""; words = savedWords }
    loadCorrections()
    Setup.fnIsTaken { self.fnTaken = $0 }
  }
  func loadCorrections() {
    let list = Program.call("corrections") as? [[String: Any]] ?? []
    corrections = list.reversed().map { Correction(wrong: $0["wrong"] as? String ?? "", right: $0["right"] as? String ?? "", hint: $0["hint"] as? Bool ?? false) }
  }
  func set(_ what: String, _ value: Any) { Program.call("set", what, value); load() }
  func setLogin(_ yes: Bool) { problem = LoginItem.set(yes); atLogin = LoginItem.isOn }
  func saveWords() {
    guard words != savedWords else { return }
    if Program.call("setWords", words) as? Bool == true { savedWords = words; problem = nil } else { problem = "Couldn't save your words." }
  }
  func teach() {
    if Program.call("teach", wrong, right) as? Bool == true { (wrong, right) = ("", ""); loadCorrections() }
  }
  func forget(_ c: Correction) { Program.call("forget", c.wrong); loadCorrections() }
}

struct SettingsView: View {
  @ObservedObject var settings: Settings
  let version: String
  var remove: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Picker("Page", selection: $settings.page) { Text("General").tag("general"); Text("My words").tag("words"); Text("Corrections").tag("corrections"); Text("About").tag("about") }
        .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 14).padding(.bottom, 4)
      switch settings.page {
      case "words": words
      case "corrections": corrections
      case "about": about
      default: general
      }
    }
    .frame(width: 540, height: 500, alignment: .top)
  }

  private var general: some View {
    Form {
      Section {
        Picker("Talk key", selection: Binding(get: { settings.key }, set: { settings.set("key", $0) })) { Text("fn").tag("fn"); Text("Right Option").tag("rightOption") }
        if settings.fnTaken && settings.key == "fn" {
          HStack {
            Text("fn opens something else on this Mac too.").foregroundStyle(.secondary)
            Spacer()
            Button("Keyboard settings…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) }
          }
        }
      } footer: { Note("Hold it to talk, or tap it for hands-free and tap again to finish. Esc cancels.") }
      Section {
        Toggle("Keep the mic ready", isOn: Binding(get: { settings.keepReady }, set: { settings.set("keepReady", $0) }))
      } footer: { Note("Your first word is never cut off. The last second of sound is held in memory, never saved, and the orange mic dot stays on.") }
      Section {
        Toggle("Open when I log in", isOn: Binding(get: { settings.atLogin }, set: { settings.setLogin($0) }))
        Toggle("Keep a history of dictations", isOn: Binding(get: { settings.history }, set: { settings.set("history", $0) }))
        if settings.history { HStack { Text("A plain text file on this Mac.").foregroundStyle(.secondary); Spacer(); Button("Open it") { Program.call("openHistory") } } }
      } footer: { if let problem = settings.problem { Text(problem).foregroundStyle(.red) } }
    }
    .formStyle(.grouped).scrollContentBackground(.hidden)
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Names and terms you say a lot, one per line. Dictation listens out for them.").foregroundStyle(.secondary)
      TextEditor(text: $settings.words).font(.system(size: 14)).padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
        .onChange(of: settings.words) { settings.saveWords() }
      Note("Saved as you type, and used from your next dictation on.")
      if let problem = settings.problem { Text(problem).foregroundStyle(.red) }
    }.padding(20)
  }

  private var corrections: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Fix a word straight after dictating it and it's added here.").foregroundStyle(.secondary)
      List(settings.corrections) { c in
        HStack(spacing: 8) {
          Text(c.wrong).foregroundStyle(.secondary)
          Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.tertiary)
          Text(c.right).fontWeight(.medium)
          if c.hint { Text("listens for it").font(.caption).foregroundStyle(.secondary).help("“\(c.wrong)” is an everyday word, so it isn't always replaced") }
          Spacer()
          Button { settings.forget(c) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).help("Forget this one").accessibilityLabel("Forget \(c.wrong)")
        }.padding(.vertical, 2)
      }
      .overlay { if settings.corrections.isEmpty { Text("Nothing learned yet").foregroundStyle(.secondary) } }
      .clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
      HStack(spacing: 8) {
        TextField("When it hears", text: $settings.wrong)
        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
        TextField("it types", text: $settings.right).onSubmit { settings.teach() }
        Button("Add") { settings.teach() }.disabled(settings.wrong.trimmingCharacters(in: .whitespaces).isEmpty || settings.right.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }.padding(20)
  }

  private var about: some View {
    VStack(spacing: 12) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88).padding(.top, 14)
      VStack(spacing: 3) { Text("Archer Dictation").font(.title2.bold()); Text("Version \(version)").foregroundStyle(.secondary) }
      Text("Made by Archer Works, Gold Coast. Free, provided as is.\nEverything happens on this Mac. Nothing you say or type is sent anywhere.").multilineTextAlignment(.center).foregroundStyle(.secondary)
      HStack {
        Button("Website and help") { NSWorkspace.shared.open(URL(string: "https://www.archerworks.com.au/marketplace/archer-dictation")!) }
        Button("Licences") { NSWorkspace.shared.open(Bundle.main.resourceURL!.appendingPathComponent("Licences")) }
      }
      Note("Built on whisper.cpp, Lua and parts of Hammerspoon, with OpenAI's Whisper speech model. Not made or endorsed by any of them.").multilineTextAlignment(.center)
      Spacer()
      Button("Remove Archer Dictation…", role: .destructive, action: remove)
    }.padding(20).frame(maxWidth: .infinity)
  }
}

private struct Note: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading) }      // macOS 15 puts it on the right otherwise
}
