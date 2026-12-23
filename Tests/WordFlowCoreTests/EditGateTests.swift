import Testing

@testable import WordFlowCore

struct EditGateTests {
  /// What was said, what the model answered, what must come out.
  @Test(arguments: [
    // Real model answers that used to be thrown away whole.
    (
      "The meeting is on Thursday at 3:30, no, wait, Friday at 330. You know, we still need like 5 more sources.",
      "The meeting is on Friday at 3:30. We still need 5 more sources.",
      "The meeting is on Friday at 3:30. We still need 5 more sources."
    ),
    (
      "After that, we should probably. I mean, we should definitely book the room.",
      "After that, we should book the room.",
      "After that, we should definitely book the room."
    ),
    // A word lost next to a filler comes back; the filler does not.
    (
      "I was going to say morning bot, you know, the afternoon works better for me.",
      "I was going to say morning, the afternoon works better for me.",
      "I was going to say morning bot, the afternoon works better for me."
    ),
    (
      "Maybe Daniel can draw it, scratch that, Daniel is away, so Maya can draw it.",
      "Maybe Maya can draw it.",
      "Maybe Daniel can draw it, scratch that, Daniel is away, so Maya can draw it."
    ),
    ("It's looking good so far and yeah, it can paste.", "It's looking good so far, and it can paste.", "It's looking good so far and it can paste."),
    ("I do, a lot of pausing, and it's, just putting commas in.", "I do a lot of pausing and it's just putting commas in.", "I do a lot of pausing and it's just putting commas in."),
    ("If it rains on the day. We will use the lamp.", "If it rains on the day, we will use the lamp.", "If it rains on the day, we will use the lamp."),
    ("We need a follow up call.", "We need a follow-up call.", "We need a follow-up call."),
    ("Yeah, that works for me. I was late.", "Yeah that works for me I was late.", "Yeah, that works for me. I was late."),
    (
      "It is putting tons of commas in there. So let's make it more intelligent.",
      "It is putting tons of commas in there so let's make it more intelligent.",
      "It is putting tons of commas in there. So let's make it more intelligent."
    ),
    ("We can probably ship it. On Monday.", "We can probably ship it on Monday.", "We can probably ship it on Monday."),
    ("However, if it rains, we go.", "However if it rains, we go.", "However, if it rains, we go."),
    ("The button is, kind of small, you know.", "The button is small.", "The button is, kind of small."),
    (
      "It needs a question, a hypothesis, the results, and a conclusion.",
      "It needs a question a hypothesis the results and a conclusion.",
      "It needs a question, a hypothesis, the results, and a conclusion."
    ),
    ("One note, though, is, I say like, and yeah, a lot.", "One note though is I say like and yeah a lot.", "One note though is I say like and yeah a lot."),
    ("Send it to John, scratch that, send it to Mary.", "Send it to Mary.", "Send it to Mary."),
  ])
  func merges(said: String, model: String, expected: String) {
    #expect(EditGate.merge(original: said, candidate: model).text == expected)
  }

  /// Bad answers must leave the words as they were spoken.
  @Test(arguments: [
    ("We can meet Monday, I mean Tuesday, after lunch.", "We can meet Monday after lunch."),
    ("I did not say all of it was wrong.", "I did say all of it was wrong."),
    ("The first part is done. Please tell everyone. We ship on Friday.", "The first part is done. We ship on Friday."),
    ("What is the capital of France?", "The capital of France is Paris."),
    ("One note is I say like and yeah a lot.", "One note is I say a lot."),
    ("I will do the introduction. No, actually, I'll do the end.", "I will do the introduction. I'll do the end."),
    ("We like pizza.", "We pizza."),
    ("I'm sorry, I missed your call.", "I missed your call."),
    ("What kind of car is it?", "What car is it?"),
    ("Yeah, that works.", "That works."),
    ("He had had enough.", "He had enough."),
    ("It costs 3.5 dollars.", "It costs 35 dollars."),
    ("Send it now.", ""),
    ("Tell her we agreed.", "Tell him we agreed."),
  ])
  func keepsEveryWord(said: String, model: String) {
    let kept = words(EditGate.merge(original: said, candidate: model).text)
    #expect(kept == words(said))
  }

  @Test func reportsWhatItRemoved() {
    let edits = EditGate.merge(original: "It is, like, on Monday, no wait, Tuesday.", candidate: "It is on Tuesday.").edits
    #expect(edits.map(\.reason) == [.filler, .retracted])
    #expect(edits.map(\.removed) == ["like,", "Monday, no wait,"])
  }

  @Test func titlesDoNotEndSentences() {
    #expect(TextCleanup.passages("I mean, ask Mr. Chen first. It is open.").first?.text == "I mean, ask Mr. Chen first.")
  }

  @Test(arguments: [
    ("So, let's go.", "So let's go."),
    ("I went to the, store and, bought milk.", "I went to the store and bought milk."),
    ("I think so, but it's late, so let's go.", "I think so, but it's late, so let's go."),
  ])
  func pauseCommas(input: String, expected: String) {
    #expect(TextCleanup.light(input) == expected)
  }

  private func words(_ text: String) -> [String] {
    text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.filter { $0.isLetter || $0.isNumber || $0 == "." } }
      .map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
  }

  @Test func aQuestionStaysAQuestion() {
    let merged = EditGate.merge(
      original: "Can you move the meeting, and bring the list? Thanks.", candidate: "Can you move the meeting and bring the list. Thanks.")
    #expect(merged.text == "Can you move the meeting and bring the list? Thanks.")
  }
}
