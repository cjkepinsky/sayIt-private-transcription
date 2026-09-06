# SayIt

SayIt is a native macOS dictation app focused on privacy. In `Local Whisper` mode it uses an on-device WhisperKit server, so day-to-day dictation can run without an internet connection once the selected model is cached. An optional OpenAI backend is available when cloud transcription is preferred.

Tested on a MacBook Pro with Apple M1 Pro and 16 GB RAM.

SayIt is designed for Polish-first mixed-language dictation: Polish sentences can include English technical terms, acronyms, product names, and short phrases without forcing translation. When using a multilingual Whisper backend, `Auto` language mode can also handle other supported languages, such as German with English insertions, although Polish plus English is the primary tested workflow and quality depends on the selected model/backend.

## License

SayIt is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE). You may review, build, run, and use it for private, educational, hobby, and other noncommercial purposes.

Recruiters and hiring teams may view, clone, build, and run this project solely for candidate evaluation. Commercial use, resale, redistribution as a product, offering the software as a service, or incorporation into commercial software requires explicit written permission from the author.

## Current MVP

- Menu bar app with a transcript window.
- Custom blue microphone menu bar icon.
- Record/stop from the window, menu bar, `Cmd+Shift+D`, or a configurable global hotkey.
- Menu bar icon turns red while recording and spins while transcribing.
- Records compressed mono `m4a` audio for faster uploads on slower connections, with WAV fallback.
- Shows transcription timing and uploaded audio size diagnostics.
- Automatically copies the latest transcription to the clipboard and can try to paste it into the active app.
- Microphone picker in the window and menu bar, with remembered device selection and automatic restore when macOS switches input devices.
- Can reduce speaker volume by 90% while recording, then restore the previous volume.
- Can register itself as a macOS Login Item and launch when the user logs in.
- Paste diagnostics show the captured target app, Accessibility status, activation result, and Cmd+V event status.
- Persistent transcription history with configurable retention.
- Retries transcription once when the network request times out or the connection is lost.
- Uses short-lived transcription network sessions with fast retry to avoid stale mobile-router connections.
- Optional OpenAI backend using `gpt-4o-mini-transcribe` by default.
- Local backend for an OpenAI-compatible Whisper endpoint on your LAN.
- Polish-first mixed-language prompt with support for English technical vocabulary and acronyms.
- API key stored in local app preferences for this development build.

## Screenshots

### Menu bar controls

The menu bar app exposes quick actions for starting dictation, choosing the microphone, showing the transcript window, copying the latest transcript, paste automation, speaker-volume reduction, and launch-at-login.

<img src="docs/screenshots/menu-bar-controls.png" alt="SayIt menu bar controls" width="720">

### Local transcription window

The main window shows the selected transcription backend, language, microphone, technical vocabulary hints, the current transcript, and retained transcription history.

<img src="docs/screenshots/main-window-local-whisper.png" alt="SayIt main transcription window using Local Whisper" width="900">

### Controls and diagnostics

SayIt includes configurable shortcuts, paste automation, audio ducking, launch-at-login, Accessibility status, transcription timing, and paste diagnostics.

<img src="docs/screenshots/controls-diagnostics.png" alt="SayIt controls and paste diagnostics" width="900">

### Recording state

During recording, SayIt shows a clear red recording state, elapsed time, and stop control while keeping previous transcript history visible.

<img src="docs/screenshots/recording-state.png" alt="SayIt recording state with elapsed timer" width="900">

## Run

For microphone permissions, prefer running the packaged app bundle:

```bash
./Scripts/package-app.sh
open build/SayIt.app
```

You can also build from SwiftPM:

```bash
swift build
```

## Release installer

Build a release app bundle plus distributable artifacts:

```bash
./Scripts/build-release.sh
```

The script creates:

```text
build/release/SayIt-0.1.4.dmg
build/release/SayIt-0.1.4.zip
build/release/SayIt-0.1.4.dmg.sha256
build/release/SayIt-0.1.4.zip.sha256
```

The DMG is the main installer-style artifact: open it, then drag `SayIt.app` to `Applications`.

This local release is signed with the first available Apple Development identity when possible, otherwise ad-hoc signed. It is not notarized with Apple Developer ID, so macOS may show an unidentified developer warning for downloaded builds until Developer ID signing and notarization are added.

## OpenAI backend

1. Open SayIt.
2. Select `OpenAI`.
3. Paste your OpenAI API key.
4. Keep the default model `gpt-4o-mini-transcribe`, or use `gpt-4o-transcribe` for higher quality.
5. Set language to `Polish` for your main workflow.

The prompt field is seeded with technical terms like `MVP`, `API`, `Swift`, `macOS`, and `Whisper`. Add your own terms separated by commas.

## History

SayIt saves completed transcriptions in:

```text
~/Library/Application Support/SayIt/transcription-history.json
```

Use `Keep history` to choose how long entries are retained: 1 day, 3 days, 1 week, 1 month, 6 months, or forever.

## Local Whisper backend

The release DMG contains `SayIt.app`, but it does not bundle WhisperKit, `whisperkit-cli`, or local model files. To use offline/local transcription, install WhisperKit CLI once on the same Mac. SayIt can then start the local WhisperKit server automatically when the backend is set to `Local Whisper` and the endpoint uses `127.0.0.1` or `localhost`.

Install WhisperKit CLI with Homebrew:

```bash
brew install whisperkit-cli
```

Use this WhisperKit endpoint in SayIt:

```text
http://127.0.0.1:50060/v1/audio/transcriptions
```

SayIt looks for `whisperkit-cli` in the normal app environment plus common Homebrew paths such as `/opt/homebrew/bin` and `/usr/local/bin`. If the server is not running after a Mac restart, SayIt will try to start it before transcribing. You can also use the `Check Local Whisper Server` button in the Local Whisper settings section.

SayIt sends `response_format=verbose_json` for this backend so it can read WhisperKit language metadata.

After a Mac restart or a cold model start, WhisperKit can spend a while on `Loading model`; SayIt waits for the local server for up to 3 minutes before reporting a connection problem.

Older SayIt setups may have installed a separate `com.krzysztof.sayit.whisperkit` LaunchAgent. Current builds automatically unload and archive that legacy launcher before managing WhisperKit themselves, preventing duplicate model loads and repeated `Address already in use` failures.

Manual server start, useful for debugging:

```bash
whisperkit-cli serve \
  --model large-v3-v20240930_626MB \
  --host 127.0.0.1 \
  --port 50060 \
  --without-timestamps \
  --verbose
```

On first start, WhisperKit may download and prepare the selected model; after the model is cached, transcription runs locally.

To verify that the server is listening only on the local machine:

```bash
lsof -nP -iTCP:50060 -sTCP:LISTEN
```

Expected address:

```text
127.0.0.1:50060
```

Alternative whisper.cpp-style endpoint:

```text
http://127.0.0.1:8080/v1/audio/transcriptions
```

Privacy note: when the endpoint is bound to `127.0.0.1`, dictation audio is sent only to the local machine. WhisperKit may need internet access to download the selected model the first time it is installed or changed; after the model is cached, transcription runs locally.

If Local Whisper returns an empty transcript, SayIt retries once without the prompt. If that still returns no text, it preserves the audio in `~/Library/Application Support/SayIt/Diagnostics` for troubleshooting.

For another machine on your network, replace `127.0.0.1` with that machine's IP address.

## Permissions

SayIt needs:

- Microphone permission for recording.
- Accessibility permission for paste automation and some global shortcut paths.
- Input Monitoring permission for reliable global hotkey detection.

If the global hotkey does not work, open System Settings and enable SayIt under Privacy & Security > Input Monitoring. If paste automation also fails, enable SayIt under Privacy & Security > Accessibility.

Local builds automatically use the first available Apple Development signing identity when possible. This helps macOS keep Accessibility and Input Monitoring permissions across app updates. Set `SAYIT_CODE_SIGN_IDENTITY` before running `Scripts/package-app.sh` to force a specific identity.

## Next stage

- Add a dedicated post-processing pass for punctuation, casing, and technical vocabulary.
- Add streaming transcription for lower latency.
