// Archer Works colours, and the few things drawn by hand.

import SwiftUI

extension Color {
  init(_ hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
  static let night = Color(0x0a131d), deep = Color(0x0b2f52), sky = Color(0x3d6e9e)
  static let paper = Color(0xeef0f2), soft = Color(0xb8bdc7), dim = Color(0x8790a0)
  static let glow = Color(.sRGB, red: 1, green: 0.62, blue: 0.18)
  static let done = Color(.sRGB, red: 0.27, green: 0.86, blue: 0.47)
}

struct Primary: ButtonStyle {
  @Environment(\.isEnabled) private var on
  func makeBody(configuration c: Configuration) -> some View {
    c.label.font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.night)
      .padding(.horizontal, 24).frame(height: 42)
      .background(Capsule().fill(Color.glow.opacity(on ? (c.isPressed ? 0.8 : 1) : 0.35)))
      .contentShape(Capsule())
  }
}

struct Quiet: ButtonStyle {
  func makeBody(configuration c: Configuration) -> some View {
    c.label.font(.system(size: 14, weight: .medium)).foregroundStyle(Color.soft.opacity(c.isPressed ? 0.6 : 1))
      .padding(.horizontal, 14).frame(height: 42).contentShape(Rectangle())
  }
}

/// The same pill you see while you dictate, moving as if someone's talking.
struct Pill: View {
  var label = "Listening", tint = Color(.sRGB, red: 1, green: 0.27, blue: 0.23), moving = true
  @Environment(\.accessibilityReduceMotion) private var still

  private static func bar(_ i: Int, _ t: Double) -> Double {
    let x: Double = Double(i)
    let shape: Double = 0.45 + 0.55 * cos((x - 6) * 0.2244)
    let voice: Double = 0.55 + 0.3 * sin(t * 2.3) * sin(t * 1.1 + 1)
    let wobble: Double = 0.68 + 0.32 * sin(t * 8 + x * 1.3)
    return 7 + 38 * shape * voice * wobble
  }

  var body: some View {
    HStack(spacing: 16) {
      Circle().fill(tint).frame(width: 13, height: 13).padding(6).background(Circle().fill(tint.opacity(0.28)))
      TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !moving)) { at in
        HStack(spacing: 5) {
          ForEach(0..<13, id: \.self) { i in Capsule().fill(.white.opacity(0.92)).frame(width: 5, height: moving ? Self.bar(i, at.date.timeIntervalSinceReferenceDate) : 6) }
        }.frame(height: 48)
      }
      Text(label).font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.94))
    }
    .padding(.leading, 20).padding(.trailing, 28).frame(height: 66)
    .background(Capsule().fill(Color(.sRGB, red: 0.05, green: 0.05, blue: 0.06)).shadow(color: .black.opacity(0.45), radius: 18, y: 8))
    .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
    .accessibilityHidden(true)
  }
}

/// What to look for in System Settings: the app's own line in the list, being switched on.
struct SwitchRow: View {
  var on: Bool
  @State private var shown = false
  @Environment(\.accessibilityReduceMotion) private var still
  var body: some View {
    let lit = on || shown
    HStack(spacing: 12) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
      Text("Archer Dictation").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.paper)
      Spacer()
      Capsule().fill(lit ? Color(.sRGB, red: 0.2, green: 0.52, blue: 0.98) : .white.opacity(0.18)).frame(width: 40, height: 23)
        .overlay(alignment: lit ? .trailing : .leading) { Circle().fill(.white).padding(2.5) }
    }
    .padding(.horizontal, 14).frame(height: 52)
    .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.06)))
    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.08)))
    .task {
      while !Task.isCancelled && !still {
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        withAnimation(.easeInOut(duration: 0.25)) { shown.toggle() }
      }
    }
    .accessibilityHidden(true)
  }
}
