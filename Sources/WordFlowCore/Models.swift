import Foundation

/// A word or phrase the user taught the app.
/// With `heard` empty it is a name to spell right ("PlaneSight"), matched by sound.
/// With `heard` filled, those exact phrases are replaced by `written`, which also makes it a snippet.
public struct WordEntry: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID
  public var written: String
  public var heard: [String]

  public init(id: UUID = UUID(), written: String, heard: [String] = []) {
    self.id = id
    self.written = written
    self.heard = heard
  }
}

public struct HistoryItem: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID
  public var date: Date
  public var text: String
  /// What the speech engine heard, before cleanup. Missing on items from older versions.
  public var raw: String?

  public init(id: UUID = UUID(), date: Date = .now, text: String, raw: String? = nil) {
    self.id = id
    self.date = date
    self.text = text
    self.raw = raw
  }
}

public enum CleanupLevel: String, Codable, CaseIterable, Sendable {
  /// Exactly what the speech engine heard.
  case off
  /// Instant rules: drops um/uh, stutters, tidies spacing and times.
  case light
  /// Light, then Apple's on-device language model for filler phrases and self-corrections.
  case smart
}

public enum TriggerKey: String, Codable, CaseIterable, Sendable {
  case fn, rightOption, rightCommand

  public var keyCode: Int64 {
    switch self {
    case .fn: 63
    case .rightOption: 61
    case .rightCommand: 54
    }
  }

  public var label: String {
    switch self {
    case .fn: "Fn (Globe)"
    case .rightOption: "Right Option"
    case .rightCommand: "Right Command"
    }
  }

  /// For tight spots such as the pill.
  public var shortLabel: String { self == .fn ? "Fn" : label }
}
