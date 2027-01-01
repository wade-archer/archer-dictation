// The window that gets you going the first time.

import SwiftUI

struct SetupView: View {
  @ObservedObject var setup: Setup
  var finish: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Pill(label: hero.0, tint: hero.1, moving: hero.2).frame(height: 176)
      page
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 48).padding(.top, 26)
        .id(setup.step).transition(.opacity)
      Footer(setup: setup, model: setup.model).padding(.horizontal, 48).frame(height: 58)
    }
    .animation(.easeInOut(duration: 0.2), value: setup.step)
    .frame(width: 560, height: 620)
    .background(alignment: .top) {
      ZStack(alignment: .top) {
        Color.night
        RadialGradient(colors: [Color.sky.opacity(0.62), Color.deep.opacity(0.4), .clear], center: UnitPoint(x: 0.5, y: 0.14), startRadius: 0, endRadius: 420)
      }
    }
    .preferredColorScheme(.dark)
    .foregroundStyle(Color.paper)
  }

  private var hero: (String, Color, Bool) {
    if setup.step == .tryIt && setup.typed > 0 { return ("Done", .done, false) }
    return ("Listening", Color(.sRGB, red: 1, green: 0.27, blue: 0.23), true)
  }

  private var key: String { setup.talkKey == "fn" ? "fn" : "Right Option" }

  @ViewBuilder private var page: some View {
    switch setup.step {
    case .welcome:
      Page("Talk instead of typing", "Hold a key, say it, let go. Your words appear wherever your cursor is.") {
        VStack(alignment: .leading, spacing: 9) {
          Point("Works in every app, and in your browser")
          Point("Works offline. Nothing you say leaves this Mac")
          Point("Learns the names and words you correct")
        }
        Button(setup.isUpdate ? "Carry on" : "Set it up") { setup.welcome() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction).padding(.top, 8)
        Small(setup.model.state == .ready ? "Your words, corrections and settings from before are kept."
          : "This downloads its speech model once, \(setup.model.size / 1_048_576) MB. The rest takes about two minutes.")
      }

    case .oldVersion:
      OldPage(setup: setup)

    case .accessibility:
      Page("Let it type for you", "macOS asks before an app can notice your talk key and type into other apps. Open Settings and switch on Archer Dictation"
        + (Setup.macOS27 ? " under \(Setup.accessibilityName)." : ".")) {
        SwitchRow(on: setup.facts.accessibility)
        HStack(spacing: 14) {
          Button("Open Settings") { setup.openAccessibility() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction)
          if setup.sent == .accessibility { Waiting("Waiting for you to switch it on") }
        }.padding(.top, 4)
        Small("It only looks at the talk key, Esc and Return, and at the box you've just dictated into, to learn from your fixes. Never at passwords.")
      }

    case .microphone:
      if setup.facts.microphone == .no {
        Page("Let it hear you", "The microphone was turned down for Archer Dictation. Open Settings and switch it on under Microphone.") {
          SwitchRow(on: false)
          HStack(spacing: 14) {
            Button("Open Settings") { setup.askMicrophone() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction)
            if setup.sent == .microphone { Waiting("Waiting for you to switch it on") }
          }.padding(.top, 4)
        }
      } else {
        Page("Let it hear you", "macOS asks before an app can use the microphone. Click the button, then Allow.") {
          Button("Use the microphone") { setup.askMicrophone() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction)
          Small("Each recording is turned into text on this Mac and then deleted.")
        }
      }

    case .keepReady:
      Page("Keep the mic ready?", "You can change this later in the settings.") {
        Choice("Yes, always ready", "Your first word is never cut off. The last second of sound is held in memory, never saved, and the orange mic dot stays on in the menu bar.") { setup.keepReady(true) }
        Choice("No, only while I dictate", "The mic opens when you press the key. Wait until you see “Listening” before you talk.") { setup.keepReady(false) }
      }

    case .talkKey:
      Page("Free up the fn key", "On this Mac fn opens something of its own, such as the emoji picker. Set “Press fn key to” or “Press 🌐 key to” to Do Nothing.") {
        HStack(spacing: 14) {
          Button("Open Keyboard settings") { setup.openKeyboard() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction)
          if setup.sent == .talkKey { Waiting("Waiting for “Do Nothing”") }
        }
        HStack(spacing: 0) {
          Button("Use Right Option instead") { setup.useRightOption() }.buttonStyle(Quiet()).padding(.leading, -14)
          Button("Leave it") { setup.leaveFnAsItIs() }.buttonStyle(Quiet())
        }
      }

    case .tryIt:
      TryPage(setup: setup, key: key, finish: finish)
    }
  }
}

private struct OldPage: View {
  @ObservedObject var setup: Setup
  @State private var bin = false
  var body: some View {
    Page("Swap out the older version", "Dictation already runs inside Hammerspoon on this Mac. Both would answer the talk key, so the older one has to go. Your words, corrections and settings stay.") {
      if !setup.old.hammerspoonDoesMore { Toggle("Put Hammerspoon in the Bin too. Nothing else is using it", isOn: $bin).toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(Color.soft) }
      HStack(spacing: 14) {
        Button("Swap it") { setup.swapOld(binHammerspoon: bin) }.buttonStyle(Primary()).keyboardShortcut(.defaultAction).disabled(setup.swapping)
        if setup.swapping { Waiting("Closing Hammerspoon") }
      }
      if setup.old.hammerspoonDoesMore { Small("You use Hammerspoon for something else as well. That carries on.") }
      if let problem = setup.problem { Trouble(problem) }
    }
  }
}

private struct TryPage: View {
  @ObservedObject var setup: Setup
  var key: String, finish: () -> Void
  @FocusState private var writing: Bool

  /// macOS 15 doesn't listen while the page is still coming in, and then your words have nowhere to go. So this asks until the cursor is there.
  private func putCursorThere(_ again: Int = 12) {
    writing = true
    if again > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if !writing { putCursorThere(again - 1) } } }
  }

  private var tips: some View {
    VStack(alignment: .leading, spacing: 6) {
      if setup.model.state != .ready { Tip("Hold \(key)", "to talk, and let go when you're done") }
      Tip("Tap \(key)", "to talk hands-free. Tap again to finish")
      Tip("Esc", "cancels")
      Tip("Fix a word", "straight after, and it learns")
    }
  }

  var body: some View {
    let ready = setup.model.state == .ready
    Page(setup.typed > 0 ? "That's it. You're set up" : ready ? "Try it" : "Nearly there",
         setup.typed > 0 ? "It works like this everywhere: email, messages, your browser. Look for the mic in the menu bar."
           : ready ? "Hold \(key), say something, and let go."
           : setup.model.isComing ? "Dictation starts by itself as soon as its speech model is here. You can close this window."
           : "Only the speech model is missing. Dictation starts as soon as it's here.") {
      if ready {
        TextEditor(text: $setup.tried).font(.system(size: 15)).scrollContentBackground(.hidden).focused($writing)
          .padding(.horizontal, 9).padding(.vertical, 10).frame(height: 84)
          .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.07)))
          .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(writing ? Color.glow.opacity(0.7) : .white.opacity(0.12)))
          .overlay(alignment: .topLeading) { if setup.tried.isEmpty { Text("Your words appear here").font(.system(size: 15)).foregroundStyle(Color.dim).padding(.leading, 14).padding(.top, 10).allowsHitTesting(false) } }
          .scrollIndicators(.never)
          .onAppear { putCursorThere() }
        if !setup.engineReady { Waiting("Getting the speech engine ready. The first time takes up to half a minute") }
        else { tips }
      } else {
        tips
      }
      if let problem = setup.problem { Trouble(problem) }
      Spacer(minLength: 0)
      HStack {
        Toggle("Open when I log in", isOn: Binding(get: { setup.opensAtLogin }, set: { setup.atLogin($0) })).toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(Color.soft)
        Spacer()
        Button("Done", action: finish).buttonStyle(Primary()).disabled(!ready && !setup.model.isComing)
      }
    }
    .onAppear { setup.atLoginFirstTime() }
  }
}

// ---------------------------------------------------------------- the pieces pages are made of

private struct Page<Content: View>: View {
  let title: String, text: String
  let content: Content
  init(_ title: String, _ text: String, @ViewBuilder _ content: () -> Content) { (self.title, self.text, self.content) = (title, text, content()) }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.system(size: 27, weight: .bold))
        Text(text).font(.system(size: 15)).foregroundStyle(Color.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
      }
      content
    }
  }
}

private struct Point: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    HStack(spacing: 10) { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.glow); Text(text).font(.system(size: 14)) }
  }
}

private struct Tip: View {
  let what: String, does: String
  init(_ what: String, _ does: String) { (self.what, self.does) = (what, does) }
  var body: some View { (Text(what).foregroundColor(.paper).bold() + Text(" " + does).foregroundColor(.soft)).font(.system(size: 13)) }
}

private struct Small: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View { Text(text).font(.system(size: 12.5)).foregroundStyle(Color.dim).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
}

private struct Trouble: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(Color(0xff9c8f)).fixedSize(horizontal: false, vertical: true) }
}

private struct Waiting: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).font(.system(size: 13)).foregroundStyle(Color.soft) } }
}

private struct Choice: View {
  let title: String, text: String, pick: () -> Void
  init(_ title: String, _ text: String, pick: @escaping () -> Void) { (self.title, self.text, self.pick) = (title, text, pick) }
  @State private var over = false
  var body: some View {
    Button(action: pick) {
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.paper)
        Text(text).font(.system(size: 13)).foregroundStyle(Color.soft).lineSpacing(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
      }
      .padding(15).frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(over ? 0.1 : 0.055)))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(over ? Color.glow.opacity(0.7) : .white.opacity(0.1)))
      .contentShape(RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain).onHover { over = $0 }
  }
}

/// How far along you are, and how far along the download is.
private struct Footer: View {
  @ObservedObject var setup: Setup
  @ObservedObject var model: SpeechModel
  var body: some View {
    HStack(spacing: 14) {
      if setup.step != .welcome {
        switch model.state {
        case .fetching(let bytes):
          Capsule().fill(.white.opacity(0.13)).frame(width: 150, height: 5)
            .overlay(alignment: .leading) { Capsule().fill(Color.glow).frame(width: max(5, 150 * Double(bytes) / Double(model.size))) }
          Text("Speech model: \(bytes / 1_048_576) of \(model.size / 1_048_576) MB").monospacedDigit()
        case .checking: ProgressView().controlSize(.small); Text("Checking the speech model")
        case .offline: Image(systemName: "wifi.slash"); Text("Waiting for the internet, to download the speech model")
        case .failed(let why): Text(why).foregroundStyle(Color(0xff9c8f)).lineLimit(2); Button("Try again") { model.fetch() }
        case .missing: Text("The speech model isn't here yet."); Button("Download it, \(model.size / 1_048_576) MB") { model.fetch() }
        case .ready: EmptyView()
        }
      }
      Spacer(minLength: 0)
    }
    .font(.system(size: 12.5)).foregroundStyle(Color.dim)
  }
}
