import Foundation

/// Merges a language model's rewrite into what was said, judging every change on its own.
/// Only fillers, stutters, taken-back words and formatting may go. Anything else the model dropped,
/// added or swapped is put back exactly as spoken, without losing its good edits nearby.
public enum EditGate {
  public struct Edit: Equatable, Sendable {
    public enum Reason: Sendable { case filler, restart, retracted, format }
    public var removed: String
    public var inserted: String
    public var reason: Reason
  }

  private typealias Token = TextCleanup.Token

  public static func merge(original: String, candidate: String) -> (text: String, edits: [Edit]) {
    let old = tokens(original)
    let new = tokens(candidate).filter { !$0.core.isEmpty }
    guard !old.isEmpty, !new.isEmpty else { return (original, []) }
    let pairs = align(old.map(key), new.map(key))
    guard !pairs.isEmpty else { return (original, []) }

    let listCommas = listCommas(old)
    // Gap n is what lies before pair n; the last one is what follows the final pair.
    var edits: [Edit] = []
    var gaps: [Gap] = []
    for n in 0...pairs.count {
      let from = n == 0 ? (old: 0, new: 0) : (old: pairs[n - 1].old + 1, new: pairs[n - 1].new + 1)
      let to = n == pairs.count ? (old: old.count, new: new.count) : pairs[n]
      gaps.append(judge(old, from.old..<to.old, Array(new[from.new..<to.new]), &edits))
    }

    var out: [Token] = []
    func append(_ token: Token, seam: Bool) {
      var token = token
      if seam { fixCase(&token, after: out.last) }
      out.append(token)
    }
    for n in 0...pairs.count {
      for (index, token) in gaps[n].tokens.enumerated() { append(token, seam: index == 0 || gaps[n].trimmed) }
      if gaps[n].endsSentence, let last = out.indices.last, !out[last].endsSentence {
        out[last].tail = out[last].tail.filter { !",;:".contains($0) } + "."
      }
      guard n < pairs.count else { break }
      let (said, model) = (old[pairs[n].old], new[pairs[n].new])
      var token = said
      if gaps[n].clean { token.core = core(said, model) }
      // The model joined two sentences that stay apart.
      if out.last?.endsSentence ?? false, said.core.first?.isUppercase ?? false, token.lower == said.lower {
        token.core = said.core
      }
      // Its punctuation only makes sense if what follows is what the model saw following.
      if gaps[n + 1].clean {
        let next = n + 1 < pairs.count ? new[pairs[n + 1].new] : nil
        let opens = n == 0 || old[pairs[n].old - 1].endsSentence
        token.tail = tail(said, model.tail, opens: opens, next: next)
        if token.tail.isEmpty, said.endsSentence, !touchesFragment(old, pairs[n].old) { token.tail = said.tail }
        if token.tail.isEmpty, listCommas.contains(pairs[n].old) { token.tail = "," }
      }
      append(token, seam: !gaps[n].clean)
    }
    return (out.map(\.text).joined(separator: " "), edits)
  }

  // MARK: - Judging one change

  private struct Gap {
    var tokens: [Token]
    /// The result reads here as the model wrote it.
    var clean: Bool
    /// Some words went and others stayed.
    var trimmed = false
    /// A removed filler carried the full stop.
    var endsSentence = false
  }

  private static func judge(_ old: [Token], _ range: Range<Int>, _ inserted: [Token], _ edits: inout [Edit]) -> Gap {
    let run = Array(old[range])
    guard !run.isEmpty else { return Gap(tokens: [], clean: inserted.isEmpty) }
    func log(_ removed: [Token], _ inserted: [Token] = [], _ reason: Edit.Reason) {
      edits.append(
        Edit(
          removed: removed.map(\.text).joined(separator: " "), inserted: inserted.map(\.text).joined(separator: " "),
          reason: reason))
    }

    if !inserted.isEmpty, run.map(key).joined() == inserted.map(key).joined(),
      !run.contains(where: { $0.core.contains(where: \.isNumber) })
    {
      log(run, inserted, .format)
      return Gap(tokens: inserted, clean: true)
    }
    if range.upperBound < old.count {
      if isRetracted(run) {
        log(run, [], .retracted)
        return Gap(tokens: [], clean: inserted.isEmpty)
      }
      if isRestart(run, before: old[range.upperBound...]) {
        log(run, [], .restart)
        return Gap(tokens: [], clean: inserted.isEmpty)
      }
    }

    let fillers = fillerIndices(old, range)
    guard !fillers.isEmpty else { return Gap(tokens: run, clean: false) }
    log(fillers.sorted().map { old[$0] }, [], .filler)
    let kept = range.filter { !fillers.contains($0) }
    return Gap(
      tokens: kept.map { old[$0] }, clean: kept.isEmpty && inserted.isEmpty, trimmed: !kept.isEmpty,
      endsSentence: fillers.contains(range.upperBound - 1) && old[range.upperBound - 1].endsSentence)
  }

  /// Unmistakable even without a pause in front.
  private static let strongCues = [
    ["no", "wait"], ["wait", "no"], ["scratch", "that"], ["make", "that"], ["or", "rather"], ["no", "actually"],
    ["no", "sorry"], ["actually", "no"],
  ]
  /// Ordinary words too, so they only count straight after a pause.
  private static let weakCues = [["actually", "make", "it"], ["make", "it"], ["i", "mean"], ["actually"], ["sorry"], ["no"], ["oops"]]

  /// "Thursday, no wait," with the new version right behind it.
  private static func isRetracted(_ run: [Token]) -> Bool {
    let words = run.map(key)
    for (cues, needsPause) in [(strongCues, false), (weakCues, true)] {
      for cue in cues where words.count > cue.count {
        for start in (1...(words.count - cue.count)).reversed() where Array(words[start..<start + cue.count]) == cue {
          if needsPause, run[start - 1].tail.isEmpty { continue }
          // Words lost after the cue would be the new version itself.
          let after = words[(start + cue.count)...]
          guard after.allSatisfy({ hesitations.contains($0) || ["wait", "no", "actually", "sorry", "like"].contains($0) })
          else { continue }
          let before = run[..<start]
          let linking: Set = ["no", "wait", "actually", "sorry", "oops", "and", "but", "so"]
          guard before.contains(where: { !linking.contains(key($0)) && !hesitations.contains(key($0)) }) else { continue }
          return before.count <= 10 && !before.dropLast().contains(where: \.endsSentence)
        }
      }
    }
    return false
  }

  /// "we should probably, we should": the words start again right after.
  private static func isRestart(_ run: [Token], before rest: ArraySlice<Token>) -> Bool {
    let loose: Set = ["probably", "maybe", "just", "like", "yeah"]
    let words = run.map(key).filter { !loose.contains($0) && !hesitations.contains($0) }
    guard !words.isEmpty, words.count <= 5, words == rest.prefix(words.count).map(key) else { return false }
    // "had had" and "that that" can be meant.
    return words.count > 1 || TextCleanup.stutters.contains(words[0])
  }

  private static let hesitations: Set = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "hmm", "ah"]

  private static func fillerIndices(_ old: [Token], _ range: Range<Int>) -> Set<Int> {
    let words = old.map(key)
    var found: Set<Int> = []
    var corrections: Set<Int> = []
    var index = range.lowerBound
    while index < range.upperBound {
      let word = words[index]
      let previous = index > 0 ? words[index - 1] : ""
      let startsSentence = index == 0 || old[index - 1].endsSentence
      let paused = !old[index].tail.isEmpty || (index > 0 && !old[index - 1].tail.isEmpty)
      let pair = index + 1 < range.upperBound ? word + " " + words[index + 1] : ""

      if hesitations.contains(word) {
        found.insert(index)
      } else if isQuoted(old, index) {
        // Talking about the word itself.
      } else if ["you know", "i mean", "kind of", "sort of"].contains(pair) {
        let meant: Set = [
          "do", "did", "dont", "if", "what", "how", "that", "a", "the", "this", "some", "any", "which", "let", "as", "when",
        ]
        // "It is kind of small" is a hedge the speaker means.
        let states: Set = ["is", "its", "was", "are", "were", "be", "im", "looks", "feels", "seems", "sounds"]
        if pair.hasSuffix(" of"), states.contains(previous) {
          index += 2
          continue
        }
        if !meant.contains(previous) || (index > 0 && !old[index - 1].tail.isEmpty) { found.formUnion([index, index + 1]) }
        if pair == "i mean" { corrections.formUnion([index, index + 1]) }
        index += 1
      } else if word == "like" {
        // "we like it", "looks like rain".
        let verbs: Set = [
          "i", "we", "you", "they", "would", "id", "wed", "youd", "theyd", "do", "dont", "didnt", "to", "looks", "look",
          "feels", "feel", "sounds", "sound", "seems", "something", "anything", "things", "stuff", "is", "was", "not",
        ]
        if paused || !verbs.contains(previous) { found.insert(index) }
      } else if word == "yeah" {
        // The first word may be the answer to someone.
        if index > 0 { found.insert(index) }
      } else if ["basically", "literally"].contains(word) || (["okay", "ok", "well"].contains(word) && startsSentence) {
        found.insert(index)
      }
      index += 1
    }
    // "Monday, I mean Tuesday": when a version is put back, so is what links it to the other one.
    return found.count < range.count ? found.subtracting(corrections) : found
  }

  /// "I say like, and yeah, a lot": every filler word in such a sentence is meant.
  private static func isQuoted(_ old: [Token], _ index: Int) -> Bool {
    let start = old[..<index].lastIndex(where: \.endsSentence).map { $0 + 1 } ?? 0
    let end = old[index...].firstIndex(where: \.endsSentence) ?? old.count - 1
    let saying: Set = ["say", "says", "saying", "said", "word", "words"]
    let fillers: Set = ["like", "yeah", "basically", "literally", "okay", "well"]
    return (start...end).contains { $0 > start && fillers.contains(key(old[$0])) && saying.contains(key(old[$0 - 1])) }
  }

  // MARK: - Words

  private static func tokens(_ text: String) -> [Token] { text.split(whereSeparator: \.isWhitespace).map(Token.init) }

  /// Equal for words that differ only in capitals, punctuation or how a number is written.
  private static func key(_ token: Token) -> String {
    let word = token.core.lowercased().filter { $0.isLetter || $0.isNumber }
    return TextCleanup.numberWords[word] ?? word
  }

  private static func core(_ said: Token, _ model: Token) -> String {
    if said.core.lowercased() == model.core.lowercased() { return model.core }
    // "330" is a time if the model says so, but "3.5" must never become "35".
    if said.core.allSatisfy(\.isNumber), model.core.wholeMatch(of: /\d{1,2}:[0-5]\d/) != nil { return model.core }
    return said.core
  }

  /// Whether the full stop after `index` has a scrap of a sentence on either side, cut off by a pause.
  private static func touchesFragment(_ tokens: [Token], _ index: Int) -> Bool {
    let start = tokens[..<index].lastIndex(where: \.endsSentence) ?? -1
    let end = tokens[(index + 1)...].firstIndex(where: \.endsSentence) ?? tokens.count - 1
    return min(index - start, end - index) <= 4
  }

  /// The commas in "eggs, some milk, and bread", which the model tends to take for pauses.
  private static func listCommas(_ tokens: [Token]) -> Set<Int> {
    let notInLists = hesitations.union([
      "i", "we", "you", "he", "she", "it", "they", "im", "its", "is", "was", "are", "were", "like", "yeah", "though", "maybe", "so",
    ])
    var found: Set<Int> = []
    for last in tokens.indices.dropLast(2)
    where tokens[last].tail == "," && ["and", "or"].contains(key(tokens[last + 1])) && !notInLists.contains(key(tokens[last + 2])) {
      var commas = [last]
      var index = last
      // Walk back while the items are short and look like items.
      while index >= 0, commas[commas.count - 1] - index <= 3, !notInLists.contains(key(tokens[index])) {
        index -= 1
        guard index >= 0, !tokens[index].endsSentence else { break }
        if tokens[index].tail == "," { commas.append(index) }
      }
      if commas.count > 1 { found.formUnion(commas) }
    }
    return found
  }

  /// "However, if it rains": here the comma is right, not a pause.
  private static let introductions: Set = [
    "however", "yes", "yeah", "no", "okay", "ok", "well", "unfortunately", "therefore", "otherwise", "anyway",
  ]

  private static func tail(_ token: Token, _ model: String, opens: Bool, next: Token?) -> String {
    let marks = ",.;:!?…"
    let said = token.tail
    guard said.allSatisfy(marks.contains) else { return said }
    let model = model.filter(marks.contains)
    // The speech model heard the voice go up. The language model only saw words.
    if said.contains("?"), model == "." { return said }
    guard let next else { return model.isEmpty ? said : model }
    // Two sentences may be joined, but not run together.
    if model.isEmpty, token.endsSentence, next.core.first?.isUppercase ?? false { return said }
    if model.isEmpty, opens, introductions.contains(token.lower) { return said }
    // Pauses already give too many commas, so the model may only take them away.
    if said.isEmpty, model == "," { return "" }
    return model
  }

  /// Capitals next to a change the model did not see the result of.
  private static func fixCase(_ token: inout Token, after previous: Token?) {
    if previous?.endsSentence ?? true {
      guard token.core.allSatisfy({ $0.isLowercase || "'’-".contains($0) }) else { return }
      token.core = token.core.prefix(1).uppercased() + token.core.dropFirst()
    } else if TextCleanup.commonWords.contains(token.lower), token.core.dropFirst().allSatisfy(\.isLowercase) {
      token.core = token.lower
    }
  }

  /// A longest common subsequence. Of equal ones it takes the latest words of `old`,
  /// because when something is said twice the second time is the one that was meant.
  private static func align(_ old: [String], _ new: [String]) -> [(old: Int, new: Int)] {
    let width = new.count + 1
    var length = [Int](repeating: 0, count: (old.count + 1) * width)
    for i in old.indices.reversed() {
      for j in new.indices.reversed() {
        length[i * width + j] =
          old[i] == new[j] && !old[i].isEmpty
          ? length[(i + 1) * width + j + 1] + 1 : max(length[(i + 1) * width + j], length[i * width + j + 1])
      }
    }
    var pairs: [(old: Int, new: Int)] = []
    var (i, j) = (0, 0)
    while i < old.count, j < new.count {
      if length[(i + 1) * width + j] == length[i * width + j] {
        i += 1
      } else if old[i] == new[j] {
        pairs.append((i, j))
        i += 1
        j += 1
      } else {
        j += 1
      }
    }
    return pairs
  }
}
