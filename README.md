<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo-light.svg" alt="WordFlow" width="460">
  </picture>
</p>

<p align="center">Hold a key, talk, let go. Clean text appears where you are typing.<br>
Everything runs on your Mac or iPhone: no account, no subscription, and no audio or text leaves it.</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.0-1f5c50" alt="Version 1.0">
  <img src="https://img.shields.io/badge/macOS-27-1f5c50" alt="macOS 27">
  <img src="https://img.shields.io/badge/iOS-27-1f5c50" alt="iOS 27">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm_Noncommercial-d99a1c" alt="License: PolyForm Noncommercial 1.0.0"></a>
</p>

<p align="center"><img src="brand/stats.png" alt="99% of words right when talking very fast. 98% when whispering fast. 0.2 seconds of waiting after talking for 91 seconds. No recordings or words sent anywhere." width="820"></p>
<p align="center"><sub>Measured with computer voices on an M1 Mac. <a href="#numbers">All the numbers</a>.</sub></p>

## iPhone

A full keyboard with a microphone at the top. Tap it, talk, tap the checkmark, and clean text appears where the cursor is.
You never leave the app you are in.

<p align="center"><img src="brand/iphone.png" alt="Four iPhone screens: the keyboard listening in Messages, the finished text, the history, and the list of words" width="900"></p>

- **Whisper or talk fast.** It listens without the filters made for calls, because those remove whispering.
- **A real keyboard too**: suggestions, autocorrect you can undo with delete, and a space bar that moves the cursor.
- **History, words and cleanup levels** work as on the Mac.
- It can't work in password fields, in apps that block other keyboards, or, most likely, in Lockdown Mode.

## Mac

<p align="center"><img src="brand/screenshot-overlay.png" alt="The overlay while listening hands-free" width="380"></p>

- **Hold Fn** (or Right Option / Right Command) and talk. Let go to insert.
- **Double-tap** to keep listening with your hands free, tap once more to finish. **Esc** cancels.
- **The overlay** at the bottom of the screen lights up when it hears you, and shows hints and problems.
- **Cleanup**: Off, Light (drops um and uh), or Smart (also filler phrases, pause commas and
  mid-sentence corrections). It works while you talk, so long dictations are ready moments after you stop.
- **Words**: names to spell right, fixes for repeated mistakes, and shortcuts ("my email").
- **History**: the last 1000 dictations, searchable, with what was heard before cleanup. Stored only on this Mac.

<p align="center"><img src="brand/screenshot-history.png" alt="Dictation history" width="640"></p>

## Numbers

| Speech | Wrong words |
| --- | --- |
| Normal | 0.9% |
| Very fast, about 380 words a minute | 0.9% |
| Very quiet | 2.6% |
| Whisper | 0.0% |
| Fast whisper | 1.7% |
| Faint whisper | 2.6% |
| Whisper in a noisy room | 3.4% |

232 words each, before cleanup, on a Mac with an M1. These are computer voices, and the whispers are made from them, so your voice will
differ. Measure it yourself with `tools/speech-bench.swift`.

- **0.2 seconds** from the end of a 91-second dictation to finished text with Smart cleanup, on the same Mac.
- **2 MB** for the Mac app and **3 MB** for the iPhone app. The models are Apple's and come with the system.
- **No outside packages.**

## Status

| Platform | State |
| --- | --- |
| Mac | 1.0, in daily use. English only. |
| iPhone | 1.0, a full keyboard that dictates in any app. English only. |
| Windows | On hold until there is a PC to build it on. [The plan is ready](windows/BRIEF.md). |

There is no download yet, so you build it yourself.

## Build

Needs Xcode 27 and macOS 27. Smart cleanup also needs Apple Intelligence turned on.

    ./build.sh            # build/WordFlow.app
    ./build.sh --install  # copy to /Applications and launch
    swift test

It asks for two permissions: Microphone, and Accessibility (to notice the key and paste into other apps).
It is signed with your Apple Development certificate if there is one, so permissions survive rebuilds.

### Building for iPhone

    ./ios/install.sh      # builds and installs on your paired iPhone

A free Apple account works: installs last 7 days, and a phone can hold 3 such apps. To sign it yourself, change
`com.jonahchang207.wordflow` in `ios/` to your own identifier.

    ./ios/test.sh         # turns the keyboard on in the simulator, types on it and dictates
    ./ios/screenshots.sh  # retakes the pictures above, with made-up dictations

Dictation happens inside the keyboard: iOS stops audio engines in a keyboard's own process, so an invisible web page in the keyboard records through WebKit instead
([where that comes from](THIRD_PARTY_NOTICES.md)). Speech recognition and cleanup then run on the iPhone. The app is for
setup, history, words and settings.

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

The logos in `brand/` are drawn by `tools/make-brand.py`, the pictures at the top by `tools/make-showcase.swift`.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, change and share for anything that isn't commercial. Selling it, or
using it in a business, needs permission. It is source-available, not open source as the OSI defines it. The microphone code
adapted from another project stays under [its own MIT license](THIRD_PARTY_NOTICES.md).

WordFlow is a personal project, inspired by Wispr Flow and not connected to it.
