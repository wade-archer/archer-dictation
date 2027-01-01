import AppKit

/// build.sh asks for this: is everything it needs in the bundle, and does it load?
if CommandLine.arguments.dropFirst() == ["--check"] {
  final class Nobody: NSObject, HSHost { func quit() {}; func relaunch() {}; func openSettings(_ page: String) {} }
  Program.isRunning = Program.open(FileManager.default.temporaryDirectory.appendingPathComponent("nothing here"), Nobody())
  let version = (Program.call("status") as? [String: Any])?["version"] as? String
  print(version ?? "damaged")
  exit(version == Place.version ? 0 : 1)
}

let theApp = App()
NSApplication.shared.delegate = theApp
NSApplication.shared.run()
