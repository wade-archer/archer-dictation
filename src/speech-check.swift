// speech-check <recording.wav>: did anyone speak in this recording?
//
// Prints "speech <0 to 1>", using the sound classifier built into macOS. Nothing
// leaves the Mac. Exit code 1 means it couldn't tell, for example because the
// recording is under a second long.
//
// Needed because Whisper makes up "Thank you." or "you" when all it hears is a
// key click. Loudness can't tell a click from a word, but this can.

import AVFoundation
import SoundAnalysis

final class Listener: NSObject, SNResultsObserving {
  var heard: Double?
  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let result = result as? SNClassificationResult else { return }
    for kind in ["speech", "whispering"] {
      heard = max(heard ?? 0, result.classification(forIdentifier: kind)?.confidence ?? 0)
    }
  }
}

guard CommandLine.arguments.count == 2 else { exit(1) }
do {
  let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
  request.windowDuration = CMTime(seconds: 0.975, preferredTimescale: 48000)
  request.overlapFactor = 0.5
  let listener = Listener()
  let file = try SNAudioFileAnalyzer(url: URL(fileURLWithPath: CommandLine.arguments[1]))
  try file.add(request, withObserver: listener)
  file.analyze()
  guard let heard = listener.heard else { exit(1) }
  print(String(format: "speech %.2f", heard))
} catch {
  FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
  exit(1)
}
