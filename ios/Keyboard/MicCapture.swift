import AVFoundation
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

  static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

  var onStarted: () -> Void = {}
  var onAudio: (AVAudioPCMBuffer) -> Void = { _ in }
  /// It stopped without being asked to.
  var onEnded: (Ending) -> Void = { _ in }

  private let web: WKWebView
  private var isReady = false
  private var wanted = false
  private var heartbeat: Task<Void, Never>?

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
      if wanted { onStarted() }
    case "audio":
      guard wanted, let text = message["data"] as? String, let data = Data(base64Encoded: text), let buffer = Self.buffer(data)
      else { return }
      onAudio(buffer)
    case "failed": end(reason.hasPrefix("NotAllowed") ? .notAllowed : .failed(reason))
    case "interrupted": end(.interrupted)
    default: break
    }
  }

  private static func buffer(_ data: Data) -> AVAudioPCMBuffer? {
    let count = data.count / 2
    guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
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
    let lastHeartbeat = 0;
    let release = () => {};
    window.captureHeartbeat = () => { lastHeartbeat = performance.now(); };
    window.stopCapture = () => release();
    window.startCapture = async () => {
      release();
      let stopping = false, stream, context, source, processor, silence, watchdog;
      const session = navigator.audioSession;
      const cleanup = () => {
        if (stopping) return;
        stopping = true;
        clearInterval(watchdog);
        if (processor) { processor.onaudioprocess = null; processor.disconnect(); }
        source?.disconnect();
        silence?.disconnect();
        stream?.getTracks().forEach(track => track.stop());
        context?.close().catch(() => {});
        try { if (session) { session.onstatechange = null; session.type = 'auto'; } } catch (_) {}
      };
      const interrupted = reason => { if (!stopping) { cleanup(); post({ type: 'interrupted', reason }); } };
      release = cleanup;
      try {
        try { if (session) session.type = 'play-and-record'; } catch (_) {}
        stream = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
        });
        if (stopping) { stream.getTracks().forEach(track => track.stop()); return; }
        stream.getAudioTracks()[0].onended = () => interrupted('track-ended');
        context = new AudioContext({ latencyHint: 'interactive' });
        await context.resume();
        if (stopping) { context.close().catch(() => {}); return; }
        processor = context.createScriptProcessor(1024, 1, 1);
        silence = context.createGain();
        silence.gain.value = 0;
        processor.connect(silence);
        silence.connect(context.destination);
        source = context.createMediaStreamSource(stream);
        source.connect(processor);
        context.onstatechange = () => { if (context.state !== 'running') interrupted('context-' + context.state); };
        if (session) session.onstatechange = () => { if (session.state === 'interrupted') interrupted('session'); };
        lastHeartbeat = performance.now();
        watchdog = setInterval(() => { if (performance.now() - lastHeartbeat > 3000) interrupted('heartbeat'); }, 500);
        const step = context.sampleRate / 16000;
        let position = 0, sum = 0, count = 0;
        processor.onaudioprocess = event => {
          const input = event.inputBuffer.getChannelData(0);
          const output = new Int16Array(Math.ceil(input.length / step) + 1);
          let written = 0;
          for (const sample of input) {
            sum += sample; count += 1; position += 1;
            if (position >= step) {
              position -= step;
              output[written++] = Math.max(-1, Math.min(1, sum / count)) * 32767;
              sum = 0; count = 0;
            }
          }
          if (written) post({ type: 'audio', data: encode(output.subarray(0, written)) });
        };
        post({ type: 'started' });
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
