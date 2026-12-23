import Foundation

/// Rule-based cleanup of a raw transcript. Every rule errs towards leaving text alone.
public enum TextCleanup {

  // MARK: - Light

  /// Instant rules. Never changes meaning.
  public static func light(_ text: String) -> String {
    text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map(lightLine)
      .joined(separator: "\n")
  }

  struct Token {
    var lead: String
    var core: String
    var tail: String

    init(_ raw: Substring) {
      var rest = raw
      let lead = rest.prefix { "\"“‘([{¿¡".contains($0) }
      rest = rest.dropFirst(lead.count)
      var end = rest.endIndex
      while end > rest.startIndex, ",.;:!?…\"'”’)]}%".contains(rest[rest.index(before: end)]) {
        end = rest.index(before: end)
      }
      self.lead = String(lead)
      core = String(rest[..<end])
      tail = String(rest[end...])
    }

    var lower: String { core.lowercased() }
    var text: String { lead + core + tail }
    var endsSentence: Bool { tail.contains { ".!?…".contains($0) } }
  }

  private static let fillers: Set = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "hmm"]

  /// A list of words that are stutters when doubled, rather than a list of legitimate doubles:
  /// "that that", "had had", "her her", "is is", "very very" and names must all survive.
  static let stutters: Set = [
    "i", "the", "a", "an", "and", "but", "or", "we", "he", "she", "they", "it", "to", "of", "in",
    "on", "at", "for", "with", "from", "my", "your", "our", "their", "if", "because", "this",
  ]

  /// Words safe to lowercase after joining a fake sentence; anything else may be a name.
  static let commonWords: Set = [
    "the", "a", "an", "and", "but", "or", "so", "to", "of", "in", "on", "at", "for", "with",
    "we", "you", "he", "she", "they", "it", "this", "that", "these", "those", "my", "your", "our",
    "meet", "go", "get", "do", "be", "have", "make", "see", "send", "call", "take", "then", "maybe",
    "just", "probably", "because", "if", "when", "what", "how", "there", "here", "is", "are",
  ]

  private static let timeLeads: Set = ["at", "by", "until", "till", "from", "before", "after", "around"]

  private static let units: Set = [
    "percent", "per", "million", "billion", "trillion", "thousand", "hundred", "grand", "k",
    "dollars", "dollar", "pounds", "pound", "euros", "cents", "bucks", "points", "times", "x",
    "km", "kilometers", "kilometres", "miles", "mile", "meters", "metres", "m", "cm", "mm", "inches",
    "feet", "ft", "kg", "kilos", "g", "grams", "lb", "lbs", "ml", "l", "liters", "litres",
    "kb", "mb", "gb", "tb", "hz", "mhz", "ghz", "volts", "v", "watts", "w", "degrees",
    "hours", "hrs", "minutes", "seconds", "days", "weeks", "months", "years",
  ]

  private static func lightLine(_ line: Substring) -> String {
    let tokens = line.split(whereSeparator: \.isWhitespace).map(Token.init)
    var out: [Token] = []
    var capitalizeNext = false
    var lowercaseNext = false
    var carriedLead = ""
    var removed = false

    for (i, original) in tokens.enumerated() {
      var token = original

      if token.core.isEmpty, token.lead.isEmpty, token.tail.allSatisfy({ ",.;:!?…".contains($0) }) {
        if let last = out.indices.last {
          out[last].tail = tidy(out[last].tail + token.tail)
          continue
        }
        if removed { continue }
      }

      if isFiller(token, next: i + 1 < tokens.count ? tokens[i + 1] : nil) {
        removed = true
        if out.last?.endsSentence ?? true {
          capitalizeNext = true
        } else if let last = out.indices.last {
          let terminal = token.tail.filter { ".!?".contains($0) }
          // An ellipsis is a pause, not the end of the sentence.
          if !terminal.isEmpty, !token.tail.contains(".."), !token.tail.contains("…") {
            out[last].tail = tidy(out[last].tail.filter { !",;:".contains($0) } + terminal)
            capitalizeNext = true
          }
        }
        // A bracketed or quoted filler takes its pair with it; a lone mark moves to a neighbour.
        let closers = token.tail.filter { "\"”’)]}".contains($0) }
        let paired = !token.lead.isEmpty && !closers.isEmpty
        if let last = out.indices.last {
          if !paired { out[last].tail += closers }
          if i == tokens.count - 1, out[last].tail == "," { out[last].tail = "" }
        }
        if !paired { carriedLead += token.lead }
        continue
      }

      // The speech engine writes a hesitation as "Ah," opening a sentence that does not exist.
      if token.core == "Ah", token.tail == ",", token.lead.isEmpty, i + 1 < tokens.count,
        let last = out.indices.last, out[last].tail == ".", !out[last].core.contains(".")
      {
        out[last].tail = ""
        lowercaseNext = true
        continue
      }

      if lowercaseNext, commonWords.contains(token.lower), token.core.dropFirst().allSatisfy(\.isLowercase) {
        token.core = token.lower
      }
      if capitalizeNext, token.core.allSatisfy({ $0.isLowercase || "'’-".contains($0) }) {
        token.core = token.core.prefix(1).uppercased() + token.core.dropFirst()
      }
      capitalizeNext = false
      lowercaseNext = false
      token.lead = carriedLead + token.lead
      carriedLead = ""
      token.tail = tidy(token.tail)

      if let previous = out.last, previous.lower == token.lower, stutters.contains(token.lower),
        token.lead.isEmpty,
        previous.tail.isEmpty || (previous.tail == "," && ["i", "the"].contains(token.lower))
      {
        out[out.count - 1].tail = token.tail
        continue
      }
      out.append(token)
    }

    dropPauseCommas(&out)
    fixTimes(&out)
    return out.map(\.text).joined(separator: " ")
  }

  private static func isFiller(_ token: Token, next: Token?) -> Bool {
    guard fillers.contains(token.lower) else { return false }
    // "ER" and "UM" are acronyms; "uh huh" and "uh oh" mean something.
    if token.core.allSatisfy(\.isUppercase) { return false }
    if token.lower == "uh", let next, ["huh", "oh"].contains(next.lower) { return false }
    return true
  }

  private static func tidy(_ tail: String) -> String {
    tail.replacing(/,{2,}/, with: ",").replacing(/,([.!?])/) { String($0.1) }
  }

  /// Nobody writes a comma after these; the engine heard a pause.
  private static let neverBeforeComma: Set = [
    "the", "a", "an", "my", "your", "our", "their", "of", "and", "but", "or", "because",
  ]

  private static func dropPauseCommas(_ tokens: inout [Token]) {
    for i in tokens.indices.dropLast() where tokens[i].tail == "," && tokens[i].lead.isEmpty {
      let opens = i == 0 || tokens[i - 1].endsSentence
      if neverBeforeComma.contains(tokens[i].core.allSatisfy(\.isUppercase) && tokens[i].core.count > 1 ? "" : tokens[i].lower)
        || (opens && tokens[i].lower == "so")
      {
        tokens[i].tail = ""
      }
    }
  }

  private static func fixTimes(_ tokens: inout [Token]) {
    for i in tokens.indices.dropFirst() {
      let before = tokens[i - 1]
      guard timeLeads.contains(before.lower), before.tail.isEmpty, tokens[i].lead.isEmpty,
        !tokens[i].tail.hasPrefix("%"),
        let match = tokens[i].core.wholeMatch(of: /([01]?[0-9]|2[0-3])\.([0-5][0-9])((?i:[ap]\.?m)?)/)
      else { continue }
      if i + 1 < tokens.count, tokens[i].tail.isEmpty, units.contains(tokens[i + 1].lower) { continue }
      tokens[i].core = "\(match.1):\(match.2)\(match.3)"
    }
  }

  // MARK: - Words

  private typealias Claim = (range: Range<String.Index>, written: String)

  /// Applies the user's words; idempotence is not required, it is called exactly once, last.
  public static func applyWords(_ text: String, _ entries: [WordEntry]) -> String {
    var phrases: [(words: [Substring], written: String)] = []
    var names: [String] = []
    for entry in entries where !entry.written.allSatisfy(\.isWhitespace) {
      let heard = entry.heard
        .map { $0.split { $0.isWhitespace || $0 == "-" } }
        .filter { !$0.isEmpty }
      if heard.isEmpty {
        names.append(entry.written)
      } else {
        phrases += heard.map { ($0, entry.written) }
      }
    }
    phrases.sort { $0.words.joined(separator: " ").count > $1.words.joined(separator: " ").count }

    // Claims are all found in the original text, so a replacement is never scanned again.
    var claims: [Claim] = []
    for phrase in phrases {
      for range in ranges(of: phrase.words, in: text) where !claims.contains(where: { $0.range.overlaps(range) }) {
        claims.append((range, phrase.written))
      }
    }

    // A snippet dictated on its own goes in without the engine's full stop.
    if claims.count == 1, let only = claims.first,
      text[..<only.range.lowerBound].allSatisfy(\.isWhitespace),
      text[only.range.upperBound...].allSatisfy({ $0.isWhitespace || ".!?…,;:".contains($0) })
    {
      return only.written
    }

    matchNames(names, in: text, claims: &claims)

    var result = ""
    var cursor = text.startIndex
    for claim in claims.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
      result += text[cursor..<claim.range.lowerBound]
      result += claim.written
      cursor = claim.range.upperBound
    }
    return result + text[cursor...]
  }

  private static func ranges(of words: [Substring], in text: String) -> [Range<String.Index>] {
    let body = words
      .map { NSRegularExpression.escapedPattern(for: String($0)).replacing(/['’]/, with: "['’]") }
      .joined(separator: "(?:[\\h-]+)")
    // Not inside a longer word, a hyphenated compound, an address or a domain.
    let pattern = "(?<![\\p{L}\\p{N}_@])(?<![\\p{L}\\p{N}][.-])\(body)(?![\\p{L}\\p{N}_@]|[.-][\\p{L}\\p{N}])"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
      .compactMap { Range($0.range, in: text) }
  }

  /// Words that real sentences are full of; a sound-alike spanning one is more likely coincidence.
  private static let glueWords: Set = [
    "and", "the", "her", "his", "him", "she", "you", "them", "they", "that", "this", "for", "not",
    "are", "was", "has", "have", "had", "all", "out", "our", "its", "can", "may", "who", "but",
    "with", "from", "then", "than",
  ]

  private static func matchNames(_ names: [String], in text: String, claims: inout [Claim]) {
    guard !names.isEmpty else { return }
    let words = text.matches(of: /[\p{L}\p{N}]+(?:['’][\p{L}]+)*/).map(\.range)

    // Exact spellings for every name come first so a looser match cannot steal their words.
    for fuzzy in [false, true] {
      for size in [3, 2, 1] where words.count >= size {
        for start in 0...(words.count - size) {
          let window = words[start..<start + size]
          let joinedByGaps = zip(window, window.dropFirst()).allSatisfy { a, b in
            text[a.upperBound..<b.lowerBound].allSatisfy { $0 == " " || $0 == "\t" || $0 == "-" }
          }
          guard joinedByGaps else { continue }
          let lower = window.first!.lowerBound
          var upper = window.last!.upperBound
          if text[window.last!].lowercased().hasSuffix("'s") || text[window.last!].lowercased().hasSuffix("’s") {
            upper = text.index(upper, offsetBy: -2)
          }
          // Try the whole window first: the name may itself end in 's.
          for end in [window.last!.upperBound, upper] {
            let range = lower..<end
            guard !claims.contains(where: { $0.range.overlaps(range) }), !isAddressPart(range, of: text)
            else { continue }
            let parts = window.map { squash(text[$0.lowerBound..<min($0.upperBound, end)]) }
            if let name = names.first(where: { sounds(parts, like: $0, fuzzy: fuzzy) }) {
              claims.append((range, name))
              break
            }
          }
        }
      }
    }
  }

  private static func isAddressPart(_ range: Range<String.Index>, of text: String) -> Bool {
    if let before = text[..<range.lowerBound].last, "./@_\\".contains(before) { return true }
    let after = text[range.upperBound...].prefix(2)
    if let first = after.first, "/@_\\".contains(first) { return true }
    return after.count == 2 && after.first == "." && (after.last!.isLetter || after.last!.isNumber)
  }

  private static func squash(_ text: some StringProtocol) -> String {
    String(text.lowercased().filter { $0.isLetter || $0.isNumber })
  }

  private static func sounds(_ parts: [String], like name: String, fuzzy: Bool) -> Bool {
    let heard = parts.joined()
    let target = squash(name)
    guard !target.isEmpty else { return false }
    if !fuzzy { return heard == target }

    guard target.count >= 6, soundKey(target).count >= 4, soundKey(heard) == soundKey(target) else { return false }
    let limit: Int
    if parts.count == 1 {
      // A lone word is often a real one ("senders" against "Sanders"), so only long names bend.
      limit = target.count >= 8 ? 1 : 0
    } else {
      guard parts.allSatisfy({ $0.count >= 3 && !glueWords.contains($0) }) else { return false }
      limit = target.count >= 9 ? 2 : 1
    }
    return editDistance(Array(heard), Array(target)) <= limit
  }

  /// A rough consonant skeleton: how a word sounds, ignoring how its vowels are spelled.
  private static func soundKey(_ word: String) -> String {
    let spelled = word
      .replacing("igh", with: "i")
      .replacing("ph", with: "f")
      .replacing("ck", with: "k")
      .replacing(/^kn/, with: "n")
      .replacing(/^wr/, with: "r")
      .replacing(/c(?=[eiy])/, with: "s")
      .replacing("c", with: "k")
      .replacing("q", with: "k")
      .replacing("z", with: "s")
    var key = String(spelled.prefix(1))
    for character in spelled.dropFirst() where !"aeiouyhw".contains(character) && character != key.last {
      key.append(character)
    }
    return key
  }

  private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
    var row = Array(0...b.count)
    for (i, x) in a.enumerated() {
      var diagonal = row[0]
      row[0] = i + 1
      for (j, y) in b.enumerated() {
        let above = row[j + 1]
        row[j + 1] = min(above + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
        diagonal = above
      }
    }
    return row[b.count]
  }

  // MARK: - Passages

  public struct Passage: Equatable, Sendable {
    public var text: String
    /// Whether it holds something for the language model to fix. The rest is best left untouched.
    public var needsRewrite: Bool
  }

  /// Long enough for context, short enough that the model doesn't start summarising.
  private static let passageLength = 350

  /// Cuts text at sentence ends, keeping a spoken correction together with what it corrects.
  public static func passages(_ text: String) -> [Passage] {
    let correction = /\b(?:no|wait|scratch that|make (?:that|it)|actually|i mean|sorry|or rather|never mind|oops)\b/.ignoresCase()
    let clutter = /\b(?:like|you know|i mean|kind of|sort of|basically|literally|okay so|yeah|number one|first|second|third)\b/.ignoresCase()
    let restart = /\b(\w+)\b[^.!?]{0,12}, \1\b/.ignoresCase()

    var result: [Passage] = []
    var joinNext = false
    var previous = ""
    var lastCorrects = false
    for sentence in sentences(of: text) {
      let corrects = sentence.contains(correction)
      // Several commas usually mean several pauses.
      let halting = sentence.count { $0 == "," } >= 2
      let dirty = corrects || halting || sentence.contains(clutter) || sentence.contains(restart)
      defer {
        previous = sentence
        lastCorrects = corrects || joinNext
      }
      // A correction gets only the sentence before it: the model overlooks it in a longer passage.
      if corrects, !joinNext, let last = result.last, last.text.count > previous.count, last.text.hasSuffix(" " + previous) {
        result[result.count - 1].text.removeLast(previous.count + 1)
        result.append(Passage(text: previous + " " + sentence, needsRewrite: true))
      } else if let last = result.last,
        joinNext || corrects || !lastCorrects && last.needsRewrite == dirty && last.text.count + sentence.count < passageLength
      {
        result[result.count - 1].text += " " + sentence
        if dirty || joinNext { result[result.count - 1].needsRewrite = true }
      } else {
        result.append(Passage(text: sentence, needsRewrite: dirty))
      }
      // "No, wait." alone: the new version is in the next sentence.
      joinNext = corrects && sentence.split(separator: " ").count <= 3
    }
    return result
  }

  private static func sentences(of text: String) -> [String] {
    var sentences: [String] = []
    var start = text.startIndex
    for end in text.ranges(of: /[.!?…]["”’)]*\s+/).map(\.upperBound) + [text.endIndex] {
      let sentence = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
      if end < text.endIndex, sentence.contains(/\b(?:Mr|Mrs|Ms|Dr|Prof|St|vs|etc|e\.g|i\.e)\.$/) { continue }
      if !sentence.isEmpty { sentences.append(sentence) }
      start = end
    }
    return sentences
  }

  // MARK: - Faithfulness

  /// Whether a language model's rewrite is still the speaker's own text.
  public static func isFaithful(_ candidate: String, to original: String) -> Bool {
    // Numbering a spoken list adds digits the speaker never said.
    let unlisted = candidate.replacing(/(?m)^[ \t]*(?:\d{1,2}[.)]|[-*•])[ \t]+/, with: "")
    let new = comparableWords(unlisted)
    let old = comparableWords(original)
    if old.isEmpty || new.isEmpty { return old.isEmpty && new.isEmpty }

    let opening = new.prefix(4).joined(separator: " ")
    let preambles = ["here is", "heres", "here are", "sure", "certainly", "cleaned", "the cleaned", "edited", "transcript"]
    if preambles.contains(where: { (opening + " ").hasPrefix($0 + " ") })
      && !old.starts(with: new.prefix(2))
    {
      return false
    }

    if new.count > old.count + min(max(2, old.count / 10), 6) { return false }

    // Words not found in order in the original: invented, answered or rearranged.
    var invented = 0
    var run = 0
    for (word, found) in zip(new, matched(new, old)) {
      // One swapped word is enough to change who did it, or whether they did.
      if !found, pivotalWords.contains(word) { return false }
      run = found ? 0 : run + 1
      invented += found ? 0 : 1
      // A share alone would let a whole added sentence hide inside a long text.
      if run > 4 { return false }
    }
    if invented > (new.count <= 3 ? 0 : max(1, new.count * 15 / 100)) { return false }

    if !keepsCorrections(Set(new), from: original) { return false }
    if dropsContent(new, from: old) { return false }

    let keep = old.count <= 30 ? 0.25 : old.count <= 60 ? 0.4 : 0.55
    return Double(new.count) >= (Double(old.count) * keep).rounded(.up)
  }

  private static let negations: Set = [
    "not", "never", "none", "nothing", "dont", "doesnt", "didnt", "cant", "cannot", "couldnt", "wont", "wouldnt",
    "shouldnt", "isnt", "arent", "wasnt", "werent", "havent", "hasnt", "hadnt",
  ]
  private static let pivotalWords = negations.union(["i", "we", "you", "he", "she", "they", "im", "were", "youre"])

  private static let looseWords: Set = [
    "actually", "basically", "could", "just", "maybe", "probably", "should", "would", "kind", "know", "like", "literally", "make", "mean", "okay",
    "really", "sort", "wait", "well", "yeah",
  ]

  /// Whether what the speaker said right after correcting themself survived. A rewrite that keeps
  /// the retracted words and loses the new ones says the opposite of what was meant.
  private static func keepsCorrections(_ words: Set<String>, from original: String) -> Bool {
    let cues = /\b(?:no,? wait|scratch that|make that|actually|i mean|sorry)\b[\s,.!?:;]*([^,.!?\n]*)/
    return original.lowercased().matches(of: cues).allSatisfy { match in
      comparableWords(String(match.1)).allSatisfy { word in
        (word.count < 4 && Int(word) == nil) || looseWords.contains(word) || words.contains(word)
      }
    }
  }

  /// Whether something the speaker said is missing, other than fillers, restarts and what they took back.
  private static func dropsContent(_ new: [String], from old: [String]) -> Bool {
    let takenBack: Set = ["no", "wait", "actually", "scratch", "make", "mean", "sorry", "rather", "oops", "mind"]
    let kept = matched(old, new)
    var start = 0
    while start < old.count {
      guard !kept[start] else {
        start += 1
        continue
      }
      let end = kept[start...].firstIndex(of: true) ?? old.count
      let run = old[start..<end]
      let content = run.filter { !looseWords.contains($0) && !fillers.contains($0) && !takenBack.contains($0) }
      let corrected = run.contains(where: takenBack.contains)
      if content.count > (corrected ? 8 : 2) { return true }
      if !corrected, content.contains(where: negations.contains) { return true }
      start = end
    }
    return false
  }

  static let numberWords: [String: String] = [
    "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
    "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12",
    "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
    "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40",
    "fifty": "50", "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90",
    "first": "1st", "second": "2nd", "third": "3rd", "okay": "ok",
  ]

  /// Lowercased words with punctuation and number formatting taken out.
  private static func comparableWords(_ text: String) -> [String] {
    var words: [String] = []
    for match in text.lowercased().matches(of: /[\p{L}\p{N}]+(?:['’][\p{L}]+)*/) {
      var word = String(match.output).filter { $0 != "'" && $0 != "’" }
      word = numberWords[word] ?? word
      if word == "percent" { continue }
      if let unit = Int(word), (1...9).contains(unit), let last = words.last, let tens = Int(last),
        (20...90).contains(tens), tens % 10 == 0
      {
        words[words.count - 1] = String(tens + unit)
      } else {
        words.append(word)
      }
    }
    return words
  }

  /// Which words of `new` belong to a longest common subsequence with `old`.
  private static func matched(_ new: [String], _ old: [String]) -> [Bool] {
    let width = old.count + 1
    var length = [Int](repeating: 0, count: (new.count + 1) * width)
    for i in new.indices.reversed() {
      for j in old.indices.reversed() {
        length[i * width + j] =
          new[i] == old[j]
          ? length[(i + 1) * width + j + 1] + 1
          : max(length[(i + 1) * width + j], length[i * width + j + 1])
      }
    }
    var found = [Bool](repeating: false, count: new.count)
    var i = 0
    var j = 0
    while i < new.count, j < old.count {
      if new[i] == old[j] {
        found[i] = true
        i += 1
        j += 1
      } else if length[(i + 1) * width + j] >= length[i * width + j + 1] {
        i += 1
      } else {
        j += 1
      }
    }
    return found
  }
}
