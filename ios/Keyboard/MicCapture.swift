import AVFoundation
import OSLog
import UIKit
import WebKit

/// The microphone, from inside a keyboard. iOS stops audio engines that run in a keyboard's own process, but a
/// keyboard may show a web view, and WebKit records in a process of its own. So an invisible page listens and
/// passes the sound back. Nothing is loaded from the internet.
///
/// Adapted from github.com/stephancill/ios-keyboard-dictation, MIT License, (c) Stephan Cilliers.
/// See THIRD_PARTY_NOTICES.md.
final class MicCapture: NSObject {
  enum Ending { case notAllowed, failed(String), interrupted }

  var onStarted: () -> Void = {}
  var onAudio: (AVAudioPCMBuffer) -> Void = { _ in }
  /// It stopped without being asked to.
  var onEnded: (Ending) -> Void = { _ in }

  private let web: WKWebView
  private var isReady = false
  private var wanted = false
  private var heartbeat: Task<Void, Never>?
  private let log = Logger(subsystem: "WordFlow", category: "microphone")

  override init() {
    let configuration = WKWebViewConfiguration()
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = []
    configuration.websiteDataStore = .nonPersistent()
    web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
    super.init()
    configuration.userContentController.add(Relay(self), name: "capture")
    web.uiDelegate = self
    web.navigationDelegate = self
    // Hidden or detached, WebKit would put the page to sleep.
    web.alpha = 0.01
    web.isUserInteractionEnabled = false
    web.accessibilityElementsHidden = true
  }

  func attach(to view: UIView) {
    view.insertSubview(web, at: 0)
    load()
  }

  func start() {
    wanted = true
    if isReady { begin() }
  }

  func stop() {
    wanted = false
    heartbeat?.cancel()
    heartbeat = nil
    web.evaluateJavaScript("stopCapture(); 0")
  }

  private func load() {
    isReady = false
    // Browsers only offer the microphone to secure pages, which this address makes it. It is never contacted.
    web.loadHTMLString(Self.page, baseURL: URL(string: "https://wordflow.invalid/"))
  }

  private func begin() {
    heartbeat?.cancel()
    heartbeat = Task { [weak self] in
      while !Task.isCancelled {
        _ = try? await self?.web.evaluateJavaScript("captureHeartbeat(); 0")
        try? await Task.sleep(for: .seconds(1))
      }
    }
    web.evaluateJavaScript("startCapture(); 0") { [weak self] _, error in
      if let error { self?.end(.failed(error.localizedDescription)) }
    }
  }

  private func end(_ ending: Ending) {
    guard wanted else { return }
    stop()
    onEnded(ending)
  }

  fileprivate func handle(_ body: Any) {
    guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
    let reason = message["reason"] as? String ?? ""
    switch type {
    case "ready":
      isReady = true
      if wanted { begin() }
    case "started":
      log.info("microphone: \(message["settings"] as? String ?? "", privacy: .public)")
      if wanted { onStarted() }
    case "audio":
      guard wanted, let text = message["data"] as? String, let data = Data(base64Encoded: text),
        let rate = message["rate"] as? Double, let buffer = Self.buffer(data, rate: rate)
      else { return }
      onAudio(buffer)
    case "failed": end(reason.hasPrefix("NotAllowed") ? .notAllowed : .failed(reason))
    case "interrupted": end(.interrupted)
    default: break
    }
  }

  private static func buffer(_ data: Data, rate: Double) -> AVAudioPCMBuffer? {
    let count = data.count / 2
    guard count > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
      let channel = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(count)
    data.withUnsafeBytes { bytes in
      for index in 0..<count {
        channel[index] = Float(bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)) / 32768
      }
    }
    return buffer
  }

  /// If the keyboard goes away without saying so, the heartbeat stops and the page lets go of the microphone.
  private static let page = """
    <!doctype html><html><body><script>
    const post = message => window.webkit.messageHandlers.capture.postMessage(message);
    const encode = samples => {
      const bytes = new Uint8Array(samples.buffer, 0, samples.length * 2);
      let binary = '';
      for (const byte of bytes) binary += String.fromCharCode(byte);
      return btoa(binary);
    };
    // Runs on the audio thread, so a busy page can't drop sound in the middle of a word.
    const recorder = URL.createObjectURL(new Blob([`
      registerProcessor('recorder', class extends AudioWorkletProcessor {
        samples = new Int16Array(1024);
        count = 0;
        process([[input]]) {
          for (const sample of input ?? []) {
            this.samples[this.count++] = Math.round(Math.max(-1, Math.min(1, sample)) * 32767);
            if (this.count === this.samples.length) { this.port.postMessage(this.samples); this.count = 0; }
          }
          return true;
        }
      });
    `], { type: 'text/javascript' }));
    let lastHeartbeat = 0;
    let release = () => {};
    window.captureHeartbeat = () => { lastHeartbeat = performance.now(); };
    window.stopCapture = () => release();
    window.startCapture = async () => {
      release();
      let stopping = false, stream, context, source, processor, watchdog;
      const session = navigator.audioSession;
      const cleanup = () => {
        if (stopping) return;
        stopping = true;
        clearInterval(watchdog);
        if (processor) { processor.port.onmessage = null; processor.disconnect(); }
        source?.disconnect();
        stream?.getTracks().forEach(track => track.stop());
        context?.close().catch(() => {});
        try { if (session) { session.onstatechange = null; session.type = 'auto'; } } catch (_) {}
      };
      const interrupted = reason => { if (!stopping) { cleanup(); post({ type: 'interrupted', reason }); } };
      release = cleanup;
      try {
        try { if (session) session.type = 'play-and-record'; } catch (_) {}
        stream = await navigator.mediaDevices.getUserMedia({
          // These are made for calls. They take whispering for noise and remove it.
          audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false },
        });
        if (stopping) { stream.getTracks().forEach(track => track.stop()); return; }
        stream.getAudioTracks()[0].onended = () => interrupted('track-ended');
        context = new AudioContext({ latencyHint: 'interactive' });
        await context.resume();
        if (stopping) { context.close().catch(() => {}); return; }
        await context.audioWorklet.addModule(recorder);
        if (stopping) return;
        processor = new AudioWorkletNode(context, 'recorder', { numberOfOutputs: 0, channelCount: 1, channelCountMode: 'explicit' });
        processor.port.onmessage = event => {
          if (!stopping) post({ type: 'audio', rate: context.sampleRate, data: encode(event.data) });
        };
        source = context.createMediaStreamSource(stream);
        source.connect(processor);
        context.onstatechange = () => { if (context.state !== 'running') interrupted('context-' + context.state); };
        if (session) session.onstatechange = () => { if (session.state === 'interrupted') interrupted('session'); };
        lastHeartbeat = performance.now();
        watchdog = setInterval(() => { if (performance.now() - lastHeartbeat > 3000) interrupted('heartbeat'); }, 500);
        post({ type: 'started', settings: JSON.stringify(stream.getAudioTracks()[0].getSettings()) + ' at ' + context.sampleRate });
      } catch (error) {
        if (stopping) return;
        cleanup();
        post({ type: 'failed', reason: error.name + ': ' + error.message });
      }
    };
    post({ type: 'ready' });
    </script></body></html>
    """
}

extension MicCapture: WKUIDelegate, WKNavigationDelegate {
  /// Skips the web page's own question. The permission given to WordFlow still decides.
  func webView(
    _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
  ) {
    decisionHandler(type == .microphone ? .grant : .deny)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    end(.interrupted)
    load()
  }
}

/// The page keeps its handler alive, so it gets this instead of the capture itself.
private final class Relay: NSObject, WKScriptMessageHandler {
  private weak var target: MicCapture?
  init(_ target: MicCapture) { self.target = target }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    target?.handle(message.body)
  }
}
