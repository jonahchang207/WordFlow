# WordFlow for Windows: build brief

Written for whoever builds it, on the Windows PC itself. The Mac app is the reference: same behaviour, native Windows code.
Target PC: Ryzen 7600X, Radeon RX 7600 XT, Windows 11. English only. Fully local: after the models are downloaded, nothing
goes over the network. No account, no telemetry.

## What it does

Hold a key, talk, let go: clean text appears at the cursor in any app. Double-tap to keep listening, tap again to finish.
Esc cancels. An overlay shows that it hears you. A tray icon opens a window with History, Words and Settings.

## Choices

| Part | Choice | Notes |
| --- | --- | --- |
| App | C#, .NET 10, WPF | WPF does transparent, click-through overlays directly |
| Speech | Whisper large-v3-turbo with Whisper.net and its Vulkan runtime | Vulkan because the GPU is AMD: no CUDA |
| Smart cleanup | A small instruct model, about 4B, 4-bit, with LLamaSharp and its Vulkan backend | Choose by measuring, see step 4 |
| Microphone | WASAPI, 16 kHz mono to the model | Raw sound. No noise suppression or echo cancellation: those remove whispering |
| Default key | Hold Right Ctrl, changeable | Windows can't see Fn |

Check current package versions and .NET 10 support before pinning them. If either Vulkan package fails on this GPU, run
whisper.cpp or llama.cpp as a local child process instead, and say so.

## What to match

Read these first. They have no system calls, and the tests say exactly what must happen.

| Swift | Port to C# with all its tests |
| --- | --- |
| `Sources/WordFlowCore/TextCleanup.swift` | Light cleanup, words and snippets, splitting into passages |
| `Sources/WordFlowCore/EditGate.swift` | Judges each change the language model makes. It must never lose a word silently |
| `Sources/WordFlowCore/TriggerGesture.swift` | Hold, double-tap, cancel |
| `Sources/WordFlow/Shared/SmartCleaner.swift` | The prompt, cleaning ahead while the user talks, time limits, falling back to Light |
| `Sources/WordFlow/Shared/Spectrum.swift` | Bars that follow quiet voices |

`Controller.swift` has the order of events, and `Pill.swift` and `brand/` have the look.

## Rules learned on the Mac

- Whispering and very fast speech must work. Test both.
- The speaker pauses a lot and says "like" and "yeah" a lot. Remove those as fillers, keep them when they mean something,
  and don't turn pauses into commas.
- Whisper invents text in silence ("Thank you."). Don't transcribe recordings without speech, and test an empty room.
- Clean finished sentences while the user is still talking, so long dictations are ready moments after they stop.
- Text is never lost: if there is nowhere to paste, leave it on the clipboard and say so. Keep the raw text in history.
- Audio stays in memory or in a temporary file, and is deleted once its text is safe.

## Windows details

- Watch the key with a low-level keyboard hook on its own thread that does almost nothing: a slow hook makes the whole PC lag,
  and Windows removes it. Ignore our own injected keys. AltGr sends a fake Left Ctrl with Right Alt, so test other layouts.
- Paste with the clipboard and Ctrl+V through `SendInput`. Wait for the trigger key to come up first. Save every clipboard format,
  restore it only if nothing else has written since, and mark ours with `ExcludeClipboardContentFromMonitorProcessing`.
- Some terminals want Ctrl+Shift+V. Handle the common ones.
- It can't type into apps running as administrator. Detect that, leave the text on the clipboard and say so.
- The overlay must never take focus (`WS_EX_NOACTIVATE`, `WS_EX_TRANSPARENT`), and must follow the active monitor and its scaling.
- Handle microphones that are unplugged, switched, or blocked in Windows privacy settings.
- Data goes in `%LOCALAPPDATA%\WordFlow`, models in a `models` folder there. Check each download's size and hash.
- Unload the models after some idle time, so games get the video memory back.

## Order of work

1. **Check the machine.** .NET 10 SDK, up-to-date AMD driver, Vulkan works, 15 GB free.
2. **Prove speech first.** A console program that transcribes a file on the GPU. Measure 10 s, 30 s and 2 min clips: normal,
   whispered and fast. Target: under 1.5 s after a 10 s clip. Stop and report if the GPU isn't used.
3. **Port the core** and all its tests. All must pass before any UI.
4. **Choose the cleanup model.** Run two or three candidates on the same spoken examples. Compare fixed mistakes, lost words
   (must be zero after EditGate), speed and video memory together with Whisper.
5. **Dictate for real:** key, microphone, paste, tray icon. Try it in Notepad, a browser, Discord, VS Code and Windows Terminal.
6. **Overlay and window**, in light and dark, at 100% and 150% scaling.
7. **Try it while a game runs**, then make the installer and start at login (off by default).

Commit after each step with the repo's own git identity only: no co-authors and no tool credits.

## Done when

- All ported tests pass, and there are no unexplained lost words.
- 20 dictations in each app above arrive correctly, with the clipboard intact.
- The overlay appears within 100 ms of the key, and idle use is about 0% CPU.
- The user has whispered, talked fast and talked for two minutes, and is happy with the text.
