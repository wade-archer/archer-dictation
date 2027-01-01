// Draws the app's icon: a voice as a row of bars, in Archer Works blue with the orange from the pill.
//   swift icon.swift <folder>.iconset
import AppKit

func draw(_ px: Int) -> Data {
  let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
  let g = NSGraphicsContext.current!.cgContext
  g.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
  func rgb(_ h: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
  let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
  g.saveGState()
  g.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(px) / 1024), blur: 24 * CGFloat(px) / 1024, color: CGColor(gray: 0, alpha: 0.35))
  g.addPath(body); g.setFillColor(rgb(0x0a131d)); g.fillPath()
  g.restoreGState()
  g.saveGState()
  g.addPath(body); g.clip()
  let space = CGColorSpace(name: CGColorSpace.sRGB)!
  g.drawLinearGradient(CGGradient(colorsSpace: space, colors: [rgb(0x175488), rgb(0x0b2f52), rgb(0x0a131d)] as CFArray, locations: [0, 0.45, 1])!, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
  g.restoreGState()
  // bigger bars when it's tiny, so they don't turn to mush
  let small = px <= 32, count = small ? 5 : 7, w: CGFloat = small ? 76 : 54, gap: CGFloat = small ? 50 : 35
  let heights: [CGFloat] = small ? [190, 330, 490, 330, 190] : [128, 236, 364, 492, 364, 236, 128]
  var x = 512 - (CGFloat(count) * w + CGFloat(count - 1) * gap) / 2
  for i in 0..<count {
    g.addPath(CGPath(roundedRect: CGRect(x: x, y: 512 - heights[i] / 2, width: w, height: heights[i]), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
    g.setFillColor(i == count / 2 ? CGColor(srgbRed: 1, green: 0.62, blue: 0.18, alpha: 1) : rgb(0xf4f6f8)); g.fillPath()
    x += w + gap
  }
  return b.representation(using: .png, properties: [:])!
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] { for k in [1, 2] { try! draw(s * k).write(to: out.appendingPathComponent("icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
