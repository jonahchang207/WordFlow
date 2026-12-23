# WordFlow

Personal dictation for the Mac. Hold a key, talk, let go, and clean text appears where you are typing.
Everything runs on this Mac: no account, no subscription, no audio or text leaves it.

- **Hold Fn** (or Right Option / Right Command) and talk. Let go to insert.
- **Double-tap** to keep listening with your hands free, tap once more to finish. **Esc** cancels.
- The overlay at the bottom of the screen lights up when it hears you, and shows hints and problems.
- **Cleanup**: Off, Light (drops um and uh), or Smart (also filler phrases, pause commas and
  mid-sentence corrections).
- **Words**: names to spell right, fixes for repeated mistakes, and shortcuts ("my email").
- **History**: the last 1000 dictations, searchable, with what was heard before cleanup. Stored only on this Mac.

It needs two permissions: Microphone, and Accessibility (to notice the key and paste into other apps).
Data is one file: `~/Library/Application Support/WordFlow/wordflow.json`. Audio is never saved.

## How it works

| Part | File |
| --- | --- |
| Speech to text: Apple's on-device `SpeechTranscriber`, fed while you talk | `SpeechEngine.swift` |
| Overlay spectrum | `Spectrum.swift`, `Pill.swift` |
| Key and gestures | `HotkeyMonitor.swift`, `TriggerGesture.swift` |
| Rules and words | `TextCleanup.swift` |
| Judges each change the model makes, so no words are lost | `EditGate.swift` |
| Smart cleanup: Apple's on-device language model, working while you talk | `SmartCleaner.swift` |
| Pasting, then restoring the clipboard | `TextInserter.swift` |
| Order of events | `Controller.swift` |

`Sources/WordFlowCore` has no UI or system calls, so the iPhone app can use it as is and the Windows app
can follow the same rules and tests.

## Build

    ./build.sh            # build/WordFlow.app
    ./build.sh --install  # copy to /Applications and launch
    swift test

Needs Xcode 27 and macOS 27. Signed with the Apple Development certificate if there is one, so permissions
survive rebuilds.

## Checking without talking

    say -o /tmp/a.aiff "Meet on Tuesday, no wait, Wednesday"
    build/WordFlow.app/Contents/MacOS/WordFlow --transcribe /tmp/a.aiff smart live
    build/WordFlow.app/Contents/MacOS/WordFlow --clean lines.txt
    build/WordFlow.app/Contents/MacOS/WordFlow --snapshot /tmp/shots

Set `WORDFLOW_DATA_DIR` to try things without touching your real words and history.
