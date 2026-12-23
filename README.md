<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo-light.svg" alt="WordFlow" width="460">
  </picture>
</p>

<p align="center">Hold a key, talk, let go. Clean text appears where you are typing.<br>
Everything runs on your Mac or iPhone: no account, no subscription, and no audio or text leaves it.</p>

<p align="center"><img src="brand/screenshot-overlay.png" alt="The overlay while listening hands-free" width="380"></p>

- **Hold Fn** (or Right Option / Right Command) and talk. Let go to insert.
- **Double-tap** to keep listening with your hands free, tap once more to finish. **Esc** cancels.
- **The overlay** at the bottom of the screen lights up when it hears you, and shows hints and problems.
- **Cleanup**: Off, Light (drops um and uh), or Smart (also filler phrases, pause commas and
  mid-sentence corrections). It works while you talk, so long dictations are ready moments after you stop.
- **Words**: names to spell right, fixes for repeated mistakes, and shortcuts ("my email").
- **History**: the last 1000 dictations, searchable, with what was heard before cleanup. Stored only on this Mac.

<p align="center"><img src="brand/screenshot-history.png" alt="Dictation history" width="640"></p>

## Status

| Platform | State |
| --- | --- |
| Mac | 1.0, in daily use. English only. |
| iPhone | 1.0, a full keyboard that dictates in any app. English only. |
| Windows | Next: [the plan](windows/BRIEF.md) |

There is no download yet, so you build it yourself.

## Build

Needs Xcode 27 and macOS 27. Smart cleanup also needs Apple Intelligence turned on.

    ./build.sh            # build/WordFlow.app
    ./build.sh --install  # copy to /Applications and launch
    swift test

It asks for two permissions: Microphone, and Accessibility (to notice the key and paste into other apps).
It is signed with your Apple Development certificate if there is one, so permissions survive rebuilds.

### iPhone

    ./ios/install.sh      # builds and installs on your paired iPhone

A free Apple account works: installs last 7 days, and a phone can hold 3 such apps. To sign it yourself, change
`com.jonahchang207.wordflow` in `ios/` to your own identifier.

    ./ios/test.sh         # turns the keyboard on in the simulator, types on it and dictates

It is a full keyboard with a microphone at the top. Dictation happens inside it, without opening the app: iOS stops
audio engines in a keyboard's own process, so an invisible web page in the keyboard records through WebKit instead
([where that comes from](THIRD_PARTY_NOTICES.md)). Speech recognition and cleanup then run on the iPhone. The app is for
setup, history, words and settings. It listens without the filters made for calls, because those remove whispering.

It can't work in password fields, in apps that block other keyboards, or, most likely, in Lockdown Mode.

## How it works

| Part | File |
| --- | --- |
| Speech to text: Apple's on-device `SpeechTranscriber`, fed while you talk | `SpeechEngine.swift` |
| Overlay spectrum | `Spectrum.swift`, `Pill.swift` |
| Key and gestures | `HotkeyMonitor.swift`, `TriggerGesture.swift` |
| Rules and words | `TextCleanup.swift` |
| Smart cleanup: Apple's on-device language model | `SmartCleaner.swift` |
| Judges each change the model makes, so it can't quietly drop what you said | `EditGate.swift` |
| Pasting, then restoring the clipboard | `TextInserter.swift` |
| Order of events | `Controller.swift` |

The Mac and iPhone apps share `Sources/WordFlow/Shared`: speech, spectrum, cleanup and storage.
`Sources/WordFlowCore` has no UI or system calls, so other platforms can share it or follow the same rules and tests.
Data is one file: `~/Library/Application Support/WordFlow/wordflow.json`. Audio is never saved.

### Checking without talking

    say -o /tmp/a.aiff "Meet on Tuesday, no wait, Wednesday"
    build/WordFlow.app/Contents/MacOS/WordFlow --transcribe /tmp/a.aiff smart live
    build/WordFlow.app/Contents/MacOS/WordFlow --clean lines.txt
    build/WordFlow.app/Contents/MacOS/WordFlow --snapshot /tmp/shots

Set `WORDFLOW_DATA_DIR` to try things without touching your real words and history.

The logos in `brand/` are drawn by `tools/make-brand.py`.

WordFlow is a personal project, inspired by Wispr Flow and not connected to it.
