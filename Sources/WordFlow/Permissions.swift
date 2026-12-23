import AVFoundation
import AppKit
import ApplicationServices
import Observation

@Observable
final class Permissions {
  private(set) var microphone = false
  private(set) var accessibility = false
  var allGranted: Bool { microphone && accessibility }

  init() { refresh() }

  func refresh() {
    microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    accessibility = AXIsProcessTrusted()
  }

  /// Shows the system prompt the first time; after a refusal, opens the right settings page.
  func requestMicrophone() {
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      Task {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
      }
    } else {
      openPrivacySettings("Privacy_Microphone")
    }
  }

  /// Registers the app in the Accessibility list, then opens that page. macOS never grants this from a prompt.
  func requestAccessibility() {
    // The literal value of kAXTrustedCheckOptionPrompt, a global var that strict concurrency rejects.
    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    openPrivacySettings("Privacy_Accessibility")
  }

  private func openPrivacySettings(_ pane: String) {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
    NSWorkspace.shared.open(url)
  }
}
