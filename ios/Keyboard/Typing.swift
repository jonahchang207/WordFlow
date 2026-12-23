import UIKit

/// What a good keyboard does besides sending letters: capitals, full stops, corrections and suggestions.
final class Typing {
  private let proxy: () -> any UITextDocumentProxy
  private let checker = UITextChecker()
  /// Names from Contacts and the user's own text replacements, as iOS shares them with keyboards.
  private var lexicon: [String: String] = [:]
  /// The user's words from WordFlow, which are never "corrected".
  private var known: Set<String> = []
  private var lastSpace = 0.0
  /// The last automatic correction, so that delete can take it back.
  private var corrected: (from: String, to: String)?
  /// Words whose correction was taken back once are left alone.
  private var rejected: Set<String> = []

  init(proxy: @escaping () -> any UITextDocumentProxy) { self.proxy = proxy }

  func learn(_ entries: [(typed: String, meant: String)]) {
    for entry in entries { lexicon[entry.typed.lowercased()] = entry.meant }
  }

  func learn(_ words: [String]) {
    known = Set(words.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
  }

  private var before: String { proxy().documentContextBeforeInput ?? "" }
  private var corrects: Bool { proxy().autocorrectionType != .no && !isAddress }
  private var isAddress: Bool {
    [.emailAddress, .URL, .webSearch, .twitter].contains(proxy().keyboardType ?? .default) && proxy().keyboardType != .twitter
  }

  /// The word being typed.
  private var word: String {
    String(before.reversed().prefix { $0.isLetter || $0 == "'" || $0 == "’" }.reversed())
  }

  var wantsCapital: Bool {
    switch proxy().autocapitalizationType ?? .sentences {
    case .none: return false
    case .allCharacters: return true
    case .words: return before.last?.isWhitespace ?? true
    default:
      let trimmed = before.trimmingCharacters(in: .whitespaces)
      guard let last = trimmed.last else { return true }
      if before.last == "\n" || last == "\n" { return true }
      return before.last == " " && ".!?".contains(last)
    }
  }

  // MARK: Keys

  func type(_ text: String) {
    // Punctuation finishes a word just as space does.
    if text.count == 1, ".,!?;:)".contains(text) { correctWord() } else { corrected = nil }
    proxy().insertText(text)
  }

  func space() {
    let now = CACurrentMediaTime()
    let text = before
    if text.hasSuffix(" "), now - lastSpace < 0.6, let previous = text.dropLast().last, previous.isLetter || previous.isNumber || previous == ")" {
      proxy().deleteBackward()
      proxy().insertText(". ")
      lastSpace = 0
      corrected = nil
      return
    }
    correctWord()
    proxy().insertText(" ")
    lastSpace = now
  }

  func enter() {
    correctWord()
    proxy().insertText("\n")
    corrected = nil
  }

  func delete() {
    if let (from, to) = corrected, before.hasSuffix(to + " ") || before.hasSuffix(to) {
      let extra = before.hasSuffix(" ") ? 1 : 0
      for _ in 0..<(to.count + extra) { proxy().deleteBackward() }
      proxy().insertText(from)
      rejected.insert(from.lowercased())
    } else {
      proxy().deleteBackward()
    }
    corrected = nil
  }

  func deleteWord() {
    corrected = nil
    let text = before
    let spaces = text.reversed().prefix { $0.isWhitespace }.count
    let letters = text.dropLast(spaces).reversed().prefix { !$0.isWhitespace }.count
    for _ in 0..<max(1, spaces + letters) { proxy().deleteBackward() }
  }

  func accept(_ suggestion: String) {
    for _ in 0..<word.count { proxy().deleteBackward() }
    proxy().insertText(suggestion + " ")
    corrected = nil
  }

  /// A dictation, spaced from what is already there.
  func insertDictation(_ text: String) {
    let needsSpace = before.last.map { $0.isLetter || $0.isNumber || ".,!?;:)]}\"”’%".contains($0) } ?? false
    proxy().insertText(needsSpace ? " " + text : text)
    corrected = nil
  }

  // MARK: Spelling

  private func correctWord() {
    corrected = nil
    let typed = word
    guard corrects, let better = correction(typed), better != typed else { return }
    for _ in 0..<typed.count { proxy().deleteBackward() }
    proxy().insertText(better)
    corrected = (typed, better)
  }

  private func correction(_ typed: String) -> String? {
    let lower = typed.lowercased()
    guard !typed.isEmpty, !rejected.contains(lower) else { return nil }
    if let replacement = lexicon[lower] { return replacement }
    if lower == "i" { return "I" }
    // Capitals inside a word are deliberate, and short words are too easy to get wrong.
    guard typed.count >= 3, !known.contains(lower), typed.dropFirst() == typed.dropFirst().lowercased(), isMisspelled(typed)
    else { return nil }
    let limit = typed.count >= 7 ? 2 : 1
    return guesses(typed).prefix(3).first { distance(lower, $0.lowercased()) <= limit }.map { match(typed, $0) }
  }

  /// Up to three words for the bar: what was typed stays reachable when it would be corrected.
  func suggestions() -> [String] {
    let typed = word
    guard corrects, !typed.isEmpty, typed.count < 25 else { return [] }
    var list: [String] = []
    if let better = correction(typed), better != typed { list = [typed, better] }
    let range = NSRange(location: 0, length: typed.utf16.count)
    let completions = checker.completions(forPartialWordRange: range, in: typed, language: "en_US") ?? []
    for word in completions.map({ match(typed, $0) }) where !list.contains(word) && word != typed { list.append(word) }
    if list.isEmpty, isMisspelled(typed) { list = guesses(typed) }
    return Array(list.prefix(3))
  }

  private func isMisspelled(_ word: String) -> Bool {
    let range = NSRange(location: 0, length: word.utf16.count)
    return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: "en_US").location != NSNotFound
  }

  private func guesses(_ word: String) -> [String] {
    checker.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count), in: word, language: "en_US") ?? []
  }

  private func match(_ typed: String, _ word: String) -> String {
    typed.first?.isUppercase == true ? word.prefix(1).uppercased() + word.dropFirst() : word
  }

  /// Edits between two words, with two swapped letters counting as one.
  private func distance(_ a: String, _ b: String) -> Int {
    let (a, b) = (Array(a), Array(b))
    var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in 0...a.count { table[i][0] = i }
    for j in 0...b.count { table[0][j] = j }
    guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
    for i in 1...a.count {
      for j in 1...b.count {
        table[i][j] = min(table[i - 1][j] + 1, table[i][j - 1] + 1, table[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
        if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { table[i][j] = min(table[i][j], table[i - 2][j - 2] + 1) }
      }
    }
    return table[a.count][b.count]
  }
}
