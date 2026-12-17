# Speek: product requirements

Updated: 2026-12-17.

## Direction

Speek is an on-device dictation app for macOS: a focused Wispr Flow alternative. It does one thing and must be excellent at it: turn speech into the text the user meant to type, in any app, privately. There is no assistant, no agent, no integrations, no tasks, no cloud providers, and no notch UI.

## Pipeline

1. **Trigger.** Hold the dictation shortcut (Fn by default) or a mouse button. Double-tap for hands-free when enabled. Esc cancels at any point. The menu bar item, or the Dock icon's menu, can start and finish a dictation.
2. **Focus and context at start.** Capture the focused field (Accessibility) and refuse password fields. Context sources, each switchable in Models: the field's text (terms, and the text around the cursor), the window's text through the Accessibility tree (nearest the cursor first, 0.35 s budget, website domain from the web area), the clipboard if it changed within 3 s before or during the dictation, and, with Screen Recording allowed, one screenshot of the focused window read by Vision OCR and discarded. Distinctive terms (names, products, identifiers, acronyms) are extracted from all of them.
3. **Recording.** Record from the selected microphone; optionally pause media; start/stop sounds. Maximum 15 minutes.
4. **Transcription.** The model chosen in Models: Parakeet TDT v3 (default, multilingual) or v2 (English) through FluidAudio on the Neural Engine, or Apple Speech (SpeechAnalyzer/SpeechTranscriber, one language, assets managed by macOS). Parakeet: recordings of 12 s or more have silences removed with VAD, and strict vocabulary boosting (CTC 110M keyword spotting, rescue pass off) rescores toward the terms. Apple Speech: the terms are passed as contextual strings.
5. **Cleanup.** Saved replacements are applied, sound-alike misspellings of terms are snapped to their spelling (unknown words only), then rule-based cleanup: filler sounds, stutters and repeated words (keeping intentional repeats), negations the recognizer lost (missing apostrophes such as "cant"; "ice" between a noun or pronoun and a state such as "ready" or "working" becomes "isn't"; "doe" before a verb becomes "don't"; real uses like "ice cream" and "the doe ran" stay), punctuation and spacing.
6. **Refinement.** Three levels in Models; each does what the one before does.
   - **Clean:** the rules above only.
   - **Refined:** the language model built into macOS (Apple Intelligence via FoundationModels; never a downloaded or third-party LLM), with permissive content-transformation guardrails and guided output, removes false starts, applies self-corrections, fixes punctuation, and follows spoken formatting, with the app, window title, the text before the cursor (300 characters) and terms as context. Runs from 9 words, or on correction and formatting cues.
   - **Polished (default):** one model call with other instructions: also fixes grammar and word choice, including misheard words that only make sense one way in context (the rules above handle the common negation mishearings first, since the on-device model does not catch them reliably on its own). Context: the text before the cursor in the same field (500 characters), which the dictation continues so the whole passage reads correctly (only the new text is typed; a repeated prefix is dropped), and up to 600 characters of the window near the cursor (Accessibility, or the screenshot's last lines when Accessibility has little). Runs from 4 words.
   - Time limit: max(3, 2.5 + words / 20) seconds; measured answers take 1.2 to 2.0 s. Skipped for unsupported languages. The output is rejected (rule-based cleanup is used) if it looks like a reply, contains prompt text, adds words, changes too many words (Refined keeps 80% of the spoken words, Polished 65%), drops a name, or times out.
Latency: context reads have the whole recording to finish and get at most 250 ms after release; anything late is skipped. The name-biasing pass (about 0.4 s) only runs when the transcript contains a word the dictionary does not know. The refiner has a hard timeout. Vision's text recognition model is warmed up at launch.

7. **Insertion.** Fit to the surrounding text (spacing, capitalization). Paste into the captured field only if it still has focus; for fields that do not report as text fields, verify that the paste landed. Otherwise keep the text behind a Copy button. The clipboard is restored after pasting.
8. **Learning.** For two minutes after insertion, watch the field. A fix of a misheard word or name inside the dictated text is saved to Vocabulary and announced in the indicator with Undo.

## Interface

- **Indicator (OSD):** on the screen with the pointer; it never takes focus. Settings > While you speak:
  - **Indicator: Pill** (default): a small clear-glass capsule. While you speak, a mini waveform scrolls right to left: a bar comes in 10 times a second and springs up from the midline with a little overshoot; the pill swells slightly with your voice. Its scale follows your loudest recent syllable (falling 8 dB a second), so soft and loud voices both show the rise and fall of words and the room stays flat. Then a spinner while transcribing and refining, messages with Copy, and "Learned ..." with Undo. It pops in on a bouncy spring.
  - **Indicator: Full**, the panel from the first Speek, only while you speak: a 420 x 112 dark glass panel with a scrolling waveform, "Dictating into <app>", and Stop / Cancel with their keys. As soon as you stop speaking it becomes the pill, so nothing large sits over the prompt box of the app you dictated into.
  - **Position:** Bottom (default), Top, Left, or Right, centered on that edge, 14 pt in from it. On the left and right edges the pill stands upright while you speak and while it works (bars come in at the bottom and rise); messages stay horizontal.
- **Show Speek in** (Settings > General): Menu bar (default), Dock, or Both. In Dock mode the menu bar icon is hidden; the Dock icon opens Speek and its menu has Start/Finish Dictation and Settings. Removing the menu bar icon with Command-drag switches to Dock. With the window open Speek is always in the Dock.
- **Menu bar:** start/finish dictation, model download progress, recent dictations (copy), open Speek, Vocabulary, Settings, Check for Updates..., Update to Speek x.y.z (only when one is out), Quit.
- **Main window:** the dark Speek shell with an icon rail: History, Models, Vocabulary, Settings.
  - History: day-grouped list (time, text, app icon and name, word count), one summary line, search, hover copy and delete, Export and Clear in the ellipsis menu; expanding an entry shows the names read on screen.
  - Models (top level, not inside Settings): speech recognition model list with download progress, size, and delete; Apple Speech language; Apple Intelligence status; cleanup level Clean/Refined/Polished; learn from corrections; the four context sources.
  - Vocabulary: two groups (added by you, learned from your corrections); add with "+" or Command-N; hover edit and delete; click to edit.
  - Settings: one page, no tabs: Shortcut (dictate, double-tap hands-free, mouse button), While you speak (indicator, position, microphone, sounds, pause media), General (show in menu bar/Dock/both, save history, open at login, updates), Permissions (Microphone, Accessibility, Screen Recording; shown first while one is missing).
  - Every page uses the same header (title plus a one-line live summary), section titles, and rows with a one-line explanation instead of icons and info buttons.

## Updates

Speek updates itself the way Blade does. It checks `update-macos-arm64.json` in the latest GitHub release at launch and every 6 hours; a failed check shows nothing. The file names the version, zip name, size and SHA-256, signed with Ed25519; only the public keys built into `SpeekUpdate.keys` are trusted. A click on Update (menu bar or Settings) downloads and checks the zip while Speek runs, starts `Speek update --wait-pid` and quits; that process swaps `/Applications/Speek.app`, keeps the old copy, opens the new one, and puts the old one back if it does not start within 30 seconds. The app binary is also a command line tool: `speek update`, `--check`, `--rollback`, and `release keygen` / `release sign` for publishing. Only a copy in an Applications folder updates. Nothing installs without a click.

Distribution, like Blade: `install.sh` is the one-line installer (`curl ... | sh`): it downloads `Speek-macos-arm64.zip` and `SHA256SUMS` from the latest release (or `SPEEK_VERSION`, or a local `SPEEK_ZIP`), checks the SHA-256 and the code signature, installs to /Applications (or ~/Applications), links `~/.local/bin/speek`, and opens Speek. `make release` builds the DMG, the zip, `SHA256SUMS` and the signed `update-macos-arm64.json`; `make publish` creates the GitHub release `v<version>`, marked latest, after checking the files match the project version.

## Boundaries

Everything runs on the Mac. The only network access is the Parakeet download from Hugging Face and the update check against GitHub releases; Apple Speech assets are downloaded by macOS. Speek is macOS 26+ only. History is capped at 500 dictations and can be turned off. Existing users keep their vocabulary (`speek.memory.vocabularyDrafts`), history file, shortcut, and microphone choice.

## Acceptance

Unit tests cover cleanup, vocabulary replacement, the refinement guard, chunking, term extraction, and the updater (signatures, tampered fields, version order, the app swap). `make e2e AUDIO=<folder>` runs the real Parakeet + Apple Intelligence pipeline on recorded clips. Manual checks: dictation into a native app, a browser, an Electron app, and a terminal; Esc cancel; focus change during processing; correction learning with Undo.
