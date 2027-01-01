// dictation-mic: records 16 kHz mono WAV files for Archer Dictation.
//
//   dictation-mic              stays open. Holds the last second of audio in
//                              memory only, so a dictation can start a moment
//                              BEFORE the key was pressed.
//   dictation-mic --ondemand   opened for one dictation, then closed.
//   dictation-mic --allowed    only says whether macOS allows it the mic: "yes" or "no".
//   --memory <seconds>         how much to hold in memory (1 unless told otherwise)
//   --key <key code>           also say when this key goes down or up
//
// The Mac's own mic is preferred. Staying open is also allowed on a wired mic
// (USB etc.), but never on Bluetooth: that would hold headphones in call mode.
// If there's no such mic, because the lid is shut say, it waits until there is.
//
// Nothing is written to disk until "start" is sent.
//
// stdin, one command per line. Each has a number, and may be sent again in case
// it was missed; repeats are answered but not acted on twice.
//   <n> start <id> <back> <path>   record to <path>, beginning <back> seconds ago
//                                  (as far as memory goes, never into the last recording)
//   <n> stop <id>                  finish a moment from now, so the last word isn't clipped
//   <n> cancel <id> <late>         throw it away; it was cancelled <late> seconds ago
//   <n> ping                       are you there?
// stdout:
//   ready <device name>            the mic is open
//   waiting                        there's no mic we may keep open yet
//   got <n>                        command received
//   started <id>
//   L <id> <dB>                    live level, only while recording
//   saved <id> <seconds> <dB>      finished; dB is its loudest moment
//   key <0 or 1>                   the watched key is up or down
//   error <message>
// Exit codes: 2 = no mic at all (--ondemand only), 3 = audio setup changed,
// 4 = the mic stopped sending audio.

import AVFoundation
import CoreAudio
import CoreGraphics
import Foundation
import IOKit

let RATE = 16000.0
let TAIL = 0.3        // seconds kept after "stop"
let WINDOW = 1024     // samples in each loudness reading (64 ms)

setvbuf(stdout, nil, _IOLBF, 0)
func say(_ s: String) { print(s); fflush(stdout) }
func uptime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

func option(_ name: String) -> String? {
  let a = CommandLine.arguments
  guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
  return a[i + 1]
}
if CommandLine.arguments.contains("--allowed") {
  say(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "yes" : "no")
  exit(0)
}
let onDemand = CommandLine.arguments.contains("--ondemand")
let memory = min(10, max(1, option("--memory").flatMap(Double.init) ?? 1))
let talkKey = option("--key").flatMap(UInt16.init)

// ---------------------------------------------------------------- find mic

/// A closed laptop's own mic is switched off, even though it's still listed.
func lidClosed() -> Bool {
  let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
  guard root != 0 else { return false }
  defer { IOObjectRelease(root) }
  let v = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
  return (v?.takeRetainedValue() as? Bool) ?? false
}

func address(_ sel: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func uint32(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> UInt32? {
  var a = address(sel), v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
  return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
}

func hasInput(_ id: AudioDeviceID) -> Bool {
  var a = address(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return false }
  let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
  defer { raw.deallocate() }
  guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return false }
  let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
  return list.contains { $0.mNumberChannels > 0 }
}

func name(_ id: AudioDeviceID) -> String {
  var a = address(kAudioObjectPropertyName)
  var n: Unmanaged<CFString>?
  var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &n) == noErr else { return "Microphone" }
  return (n?.takeRetainedValue() as String?) ?? "Microphone"
}

func pickDevice() -> AudioDeviceID? {
  let system = AudioObjectID(kAudioObjectSystemObject)
  if !lidClosed() {
    var a = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    if AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr {
      var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
      if AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr {
        for id in ids where uint32(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn
          && hasInput(id) { return id }
      }
    }
  }
  guard let id = uint32(system, kAudioHardwarePropertyDefaultInputDevice), id != 0, hasInput(id) else { return nil }
  if onDemand { return id }
  let wired = [kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt,
               kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeFireWire]
  return wired.contains(uint32(id, kAudioDevicePropertyTransportType) ?? 0) ? id : nil
}

// ---------------------------------------------------------------- recording

/// One recording, being written to disk as it's heard.
final class Take {
  let id: Int
  let path: String
  private let file: FileHandle
  private(set) var written = 0
  private(set) var peak = -100.0
  private var sum = 0.0, count = 0, failed = false

  init?(id: Int, path: String) {
    FileManager.default.createFile(atPath: path, contents: Take.header(samples: 0))
    guard let f = FileHandle(forWritingAtPath: path) else { return nil }
    f.seekToEndOfFile()
    (self.id, self.path, file) = (id, path, f)
  }

  static func header(samples: Int) -> Data {
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let bytes = UInt32(samples * 2)
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
    d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
    u32(UInt32(RATE)); u32(UInt32(RATE) * 2); u16(2); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(bytes)
    return d
  }

  private func level() -> Double {
    let db = sum > 0 ? 10 * log10(sum / Double(count)) : -100
    (sum, count) = (0, 0)
    peak = max(peak, db)
    return db
  }

  func append(_ samples: UnsafeBufferPointer<Int16>, live: Bool) {
    do { try file.write(contentsOf: Data(buffer: samples)); written += samples.count } catch {
      if !failed { failed = true; say("error can't save the recording: \(error.localizedDescription)") }
    }
    for s in samples {
      let v = Double(s) / 32768
      sum += v * v
      count += 1
      if count == WINDOW {
        let db = level()
        if live { say(String(format: "L %d %.1f", id, db)) }
      }
    }
  }

  func close(keep: Bool) {
    if count > WINDOW / 4 { _ = level() }
    if keep {
      file.seek(toFileOffset: 0)
      try? file.write(contentsOf: Take.header(samples: written))
    }
    try? file.close()
    if keep { say(String(format: "saved %d %.2f %.1f", id, Double(written) / RATE, peak)) }
    else { try? FileManager.default.removeItem(atPath: path) }
  }
}

final class Recorder {
  private let lock = NSLock()
  private var ring = [Int16](repeating: 0, count: Int(RATE * memory))
  private var total = 0          // samples heard since the mic opened
  private var lastEnd = 0        // where the last recording ended, so nothing is typed twice
  private var take: Take?
  private var open = false
  private var heardAt = uptime()

  private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

  private func finish(keep: Bool, late: Double = 0) {
    guard let t = take else { return }
    take = nil
    lastEnd = total - Int(late * RATE)
    t.close(keep: keep)
  }

  func push(_ samples: UnsafeBufferPointer<Int16>) {
    locked {
      heardAt = uptime()
      for s in samples { ring[total % ring.count] = s; total += 1 }
      take?.append(samples, live: true)
    }
  }

  func opened() { locked { open = true; heardAt = uptime() } }

  func start(_ id: Int, back: Double, path: String) {
    locked {
      guard open else { return }
      finish(keep: true)         // pressed again before the last one had finished
      guard let t = Take(id: id, path: path) else {
        say("error can't write \(path)")
        return
      }
      let from = max(total - Int(back * RATE), total - ring.count, lastEnd, 0)
      if from < total {
        (from..<total).map { ring[$0 % ring.count] }.withUnsafeBufferPointer { t.append($0, live: false) }
      }
      take = t
      say("started \(id)")
    }
  }

  func stop(_ id: Int) {
    if !locked({ take?.id == id }) { return say("saved \(id) 0 -100") }
    DispatchQueue.global().asyncAfter(deadline: .now() + TAIL) { [self] in
      locked { if take?.id == id { finish(keep: true) } }
    }
  }

  func cancel(_ id: Int, late: Double) { locked { if take?.id == id { finish(keep: false, late: late) } } }
  func saveNow() { locked { finish(keep: true) } }
  var recording: Bool { locked { take != nil } }
  var isOpen: Bool { locked { open } }
  var quietFor: Double { locked { open ? uptime() - heardAt : 0 } }
}

let rec = Recorder()

// macOS sometimes loses a key press on its way to Hammerspoon, so watch the key itself.
var keyDown: Bool?
func checkKey() {
  guard let key = talkKey else { return }
  let down = CGEventSource.keyState(.hidSystemState, key: key)
  if down != keyDown { keyDown = down; say("key \(down ? 1 : 0)") }
}

// ---------------------------------------------------------------- audio

#if TESTING
// A counting signal instead of a mic, so a test can tell exactly which samples it got.
// There's no mic while the file NO_MIC exists, and it sends nothing while GO_SILENT does.
func testFile(_ name: String) -> Bool {
  ProcessInfo.processInfo.environment[name].map(FileManager.default.fileExists(atPath:)) ?? false
}
func findMic() -> AudioDeviceID? { testFile("NO_MIC") ? nil : 1 }

// With PLAY set it's a quiet room instead: a 16 kHz recording put at that path is spoken once.
let playFile = ProcessInfo.processInfo.environment["PLAY"]
var speech: [Int16] = []
func testSamples(_ from: Int, _ to: Int) -> [Int16] {
  guard let playFile else { return (from..<to).map { Int16($0 % 30000) } }
  if let wav = FileManager.default.contents(atPath: playFile), let data = wav.range(of: Data("data".utf8)) {
    try? FileManager.default.removeItem(atPath: playFile)
    let sound = wav.subdata(in: data.upperBound + 4..<wav.count)
    speech += (0..<sound.count / 2).map { Int16(bitPattern: UInt16(sound[2 * $0]) | UInt16(sound[2 * $0 + 1]) << 8) }
  }
  let said = Array(speech.prefix(max(0, to - from)))
  speech.removeFirst(said.count)
  return said + (0..<max(0, to - from) - said.count).map { _ in Int16.random(in: -20...20) }
}

let testClock = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "test"))
func openMic(_ device: AudioDeviceID) throws {
  let began = uptime()
  var count = 0
  testClock.schedule(deadline: .now(), repeating: 0.02)
  testClock.setEventHandler {
    if testFile("GO_SILENT") { return }
    let due = Int((uptime() - began) * RATE)
    testSamples(count, due).withUnsafeBufferPointer { rec.push($0) }
    count = due
    checkKey()
  }
  testClock.resume()
}
#else
func findMic() -> AudioDeviceID? { pickDevice() }

let engine = AVAudioEngine()
let input = engine.inputNode
var tapFormat: AVAudioFormat?

func openMic(_ device: AudioDeviceID) throws {
  func fail(_ why: String) -> NSError { NSError(domain: why, code: 1, userInfo: [NSLocalizedDescriptionKey: why]) }
  if tapFormat != nil { input.removeTap(onBus: 0); tapFormat = nil }
  var dev = device
  guard let unit = input.audioUnit,
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev,
                             UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { throw fail("can't select the mic") }
  let from = input.inputFormat(forBus: 0)
  let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: RATE, channels: 1, interleaved: true)!
  guard from.sampleRate > 0, let converter = AVAudioConverter(from: from, to: to) else { throw fail("bad input format \(from)") }
  converter.downmix = true
  input.installTap(onBus: 0, bufferSize: 1024, format: from) { buf, _ in
    let cap = AVAudioFrameCount(Double(buf.frameLength) * RATE / from.sampleRate) + 64
    guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: cap) else { return }
    var fed = false
    var err: NSError?
    converter.convert(to: out, error: &err) { _, status in
      if fed { status.pointee = .noDataNow; return nil }
      fed = true; status.pointee = .haveData; return buf
    }
    if out.frameLength > 0, let p = out.int16ChannelData?[0] {
      rec.push(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
    }
    checkKey()
  }
  tapFormat = from
  try engine.start()

  // This also arrives right after the mic opens. Later ones mean a device or its
  // format changed: carry on with the new format, and give up only if we can't.
  if watchingSetup { return }
  watchingSetup = true
  NotificationCenter.default.addObserver(
    forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
    if engine.isRunning { return }
    do {
      if input.inputFormat(forBus: 0) == tapFormat { try engine.start() } else { try openMic(device) }
    } catch {
      say("error audio setup changed: \(error.localizedDescription)")
      rec.saveNow()
      exit(3)
    }
  }
}
var watchingSetup = false
#endif

var lidWhenOpened = false
var whileWaiting: Timer?      // the open mic checks the talk key as it goes. Until then, this does.

func lookForMic() {
  guard let device = findMic() else {
    if onDemand { say("error no mic to use"); exit(2) }
    if whileWaiting == nil {
      say("waiting")
      whileWaiting = Timer(timeInterval: 0.064, repeats: true) { _ in checkKey() }
      RunLoop.main.add(whileWaiting!, forMode: .common)
    }
    return DispatchQueue.main.asyncAfter(deadline: .now() + 1) { lookForMic() }
  }
  whileWaiting?.invalidate()
  lidWhenOpened = lidClosed()
  do { try openMic(device) } catch { say("error \(error.localizedDescription)"); exit(1) }
  rec.opened()
  say("ready \(name(device))")
}

/// An open mic keeps the Mac awake. That's right while you're talking, but not all day.
/// It has a queue of its own because macOS can take its time, and nothing here may wait for that.
let sleepQueue = DispatchQueue(label: "sleep")
func letMacSleep(_ yes: Bool) {
  sleepQueue.async {
    var a = address(kAudioHardwarePropertySleepingIsAllowed), v: UInt32 = yes ? 1 : 0
    AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
  }
}

var keepingAwake = false
letMacSleep(true)
lookForMic()

// The mic can stop delivering audio without any error (seen after devices were
// plugged in). If nothing has arrived for a while, save what there is and quit so
// a fresh helper is started. Also start again when the lid opens or closes.
let watchdog = Timer(timeInterval: 0.5, repeats: true) { _ in
  if rec.quietFor > (onDemand ? 4 : 1.5) {
    say("error mic stopped sending audio")
    rec.saveNow()
    exit(4)
  }
  let recording = rec.recording
  if recording != keepingAwake { keepingAwake = recording; letMacSleep(!recording) }
  if !onDemand && !recording && rec.isOpen && lidClosed() != lidWhenOpened { exit(3) }
}
RunLoop.main.add(watchdog, forMode: .common)

// ---------------------------------------------------------------- commands

DispatchQueue.global().async {
  var last = 0
  while let line = readLine() {
    let p = line.split(separator: " ", maxSplits: 4).map(String.init)
    guard p.count >= 2, let n = Int(p[0]) else { say("error unknown command"); continue }
    say("got \(n)")
    if n <= last { continue }
    last = n
    let id = p.count > 2 ? Int(p[2]) ?? 0 : 0
    let seconds = p.count > 3 ? max(0, Double(p[3]) ?? 0) : 0
    switch p[1] {
    case "start" where p.count == 5: rec.start(id, back: seconds, path: p[4])
    case "stop": rec.stop(id)
    case "cancel": rec.cancel(id, late: seconds)
    case "ping": break
    default: say("error unknown command")
    }
  }
  exit(0)   // whoever started us went away
}

RunLoop.main.run()
