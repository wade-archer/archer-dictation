// Fetches the speech model, once. It's 547 MB, so it picks up where it stopped if the connection
// drops, the Mac sleeps or you quit, and it's only used once its checksum is right.

import CryptoKit
import Foundation

final class SpeechModel: NSObject, ObservableObject, URLSessionDataDelegate {
  enum State: Equatable {
    case missing                 // not here, and not asked for yet
    case offline                 // waiting for the internet
    case fetching(Int64)         // bytes so far
    case checking
    case ready
    case failed(String)
  }

  @Published private(set) var state: State = .missing
  let size: Int64
  private let sha256: String, source: URL, file: URL, part: URL, pauses: [Double]
  private let work = DispatchQueue(label: "speech model")      // everything below happens here
  private var session: URLSession!
  private var out: FileHandle?
  private var have: Int64 = 0, began: Int64 = 0, shown = Date.distantPast
  private var tries = 0, problem: String?, stopped = false

  init(folder: URL, name: String = "ggml-large-v3-turbo-q5_0.bin", size: Int64 = 574_041_195,
       sha256: String = "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
       from: String = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/", pauses: [Double] = [1, 2, 5, 10, 20], patience: Double = 30, through: [AnyClass]? = nil) {
    file = folder.appendingPathComponent(name)
    part = folder.appendingPathComponent(name + ".part")
    source = URL(string: from + name)!
    (self.size, self.sha256, self.pauses) = (size, sha256, pauses)
    super.init()
    let how = URLSessionConfiguration.ephemeral
    how.urlCache = nil
    if let through { how.protocolClasses = through }             // only for tests
    how.timeoutIntervalForRequest = patience
    how.timeoutIntervalForResource = 7 * 86400
    let queue = OperationQueue()
    queue.underlyingQueue = work
    queue.maxConcurrentOperationCount = 1
    session = URLSession(configuration: how, delegate: self, delegateQueue: queue)
    if bytes(file) == size { state = .ready }
  }

  /// Has some of it come down already?
  var begun: Bool { bytes(part) > 0 }

  /// Will it be here by itself, without anybody doing anything?
  var isComing: Bool { switch state { case .fetching, .checking, .offline: return true; default: return false } }

  /// Begins, or carries on from where it stopped.
  func fetch() {
    switch state {
    case .missing, .failed: break
    default: return
    }
    state = .fetching(bytes(part))
    work.async { self.tries = 0; self.go() }
  }

  /// For when the app quits.
  func stop() { work.async { self.stopped = true; self.session.invalidateAndCancel() } }

  private func bytes(_ url: URL) -> Int64 {
    (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)[.size] as? Int64) ?? 0
  }
  private func show(_ new: State) { DispatchQueue.main.async { self.state = new } }

  private func go() {
    if stopped { return }
    let fm = FileManager.default, folder = part.deletingLastPathComponent()
    do {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      have = bytes(part)
      if have > size { try fm.removeItem(at: part); have = 0 }
      if have == size { return check() }
      let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
      if free < size - have + min(size, 300_000_000) { return show(.failed("There isn't enough space on this Mac. It needs about \((size - have) / 1_000_000 + 300) MB.")) }
      if have == 0 { fm.createFile(atPath: part.path, contents: nil) }
      out = try FileHandle(forWritingTo: part)
      try out?.seekToEnd()
    } catch { return show(.failed("Couldn't save the speech model: \(error.localizedDescription)")) }
    began = have
    problem = nil
    var ask = URLRequest(url: source)
    ask.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if have > 0 { ask.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
    session.dataTask(with: ask).resume()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    let answer = response as? HTTPURLResponse
    switch answer?.statusCode ?? 0 {
    case 206 where answer?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(have)-") == true:
      break
    case 200 where response.expectedContentLength == size:       // from the beginning, whatever we asked for
      try? out?.truncate(atOffset: 0)
      (have, began) = (0, 0)
    case 200:                                                    // a page of some kind, not the model
      problem = "This network answered with something else. If your Wi-Fi has a sign-in page, sign in first."
      return completionHandler(.cancel)
    case 206, 416:                                               // what we have so far is no use to it
      try? out?.truncate(atOffset: 0)
      problem = "The download couldn't carry on from where it stopped."
      return completionHandler(.cancel)
    case let code:
      problem = "The download site isn't answering properly (\(code))."
      return completionHandler(.cancel)
    }
    show(.fetching(have))
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    do { try out?.write(contentsOf: data) } catch {
      problem = "Couldn't save the speech model: \(error.localizedDescription)"
      tries = pauses.count                                       // a full disk won't mend itself
      return dataTask.cancel()
    }
    have += Int64(data.count)
    if have - began > 100_000 { tries = 0 }                      // it's getting somewhere, however often it stops
    if Date().timeIntervalSince(shown) > 0.2 { shown = Date(); show(.fetching(have)) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    try? out?.close()
    out = nil
    if stopped { return }
    if have == size && problem == nil { return check() }
    guard tries < pauses.count else {
      return show(.failed(problem ?? "The download stopped: \(error?.localizedDescription ?? "it ended early")"))
    }
    let code = (error as? URLError)?.code
    if code == .notConnectedToInternet || code == .dataNotAllowed {      // no internet at all: just wait for it
      show(.offline)
      return work.asyncAfter(deadline: .now() + pauses[min(1, pauses.count - 1)]) { self.go() }
    }
    tries += 1
    work.asyncAfter(deadline: .now() + pauses[tries - 1]) { self.go() }
  }

  private func check() {
    show(.checking)
    guard let from = try? FileHandle(forReadingFrom: part) else { return show(.failed("The download has gone missing.")) }
    var sum = SHA256()
    var more = true
    while more { autoreleasepool { let some = (try? from.read(upToCount: 4 << 20)) ?? Data(); sum.update(data: some); more = !some.isEmpty } }
    try? from.close()
    guard sum.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
      try? FileManager.default.removeItem(at: part)
      return show(.failed("The download was damaged on its way here."))
    }
    do {
      try? FileManager.default.removeItem(at: file)
      try FileManager.default.moveItem(at: part, to: file)
      show(.ready)
    } catch { show(.failed("Couldn't save the speech model: \(error.localizedDescription)")) }
  }
}

#if TESTING
extension SpeechModel { func pretend(_ new: State) { state = new } }
#endif
