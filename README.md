<p align="center">
  <img src="Speek/Assets.xcassets/AppIcon.appiconset/256-mac.png" width="96" alt="Speek icon">
</p>

<h1 align="center">Speek</h1>

<p align="center">
  <b>Open-source dictation for the Mac. Every model runs on your Mac.</b>
</p>

Hold a key, talk, let go. Clean text lands where your cursor is.

Speek is an open-source alternative to Wispr Flow and Superwhisper that does that one job and nothing else. Speech recognition, cleanup and the screen reading that gets names right all run on your Mac, with models that ship with macOS or download once. There is no account, no subscription and no server. Your voice never leaves the machine.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/aveekpatra/speek/main/install.sh | sh
```

The script downloads the latest release, checks its SHA-256 and code signature, puts Speek in /Applications, links the `speek` command in `~/.local/bin` and opens the app. After that Speek updates itself. A DMG is on the [releases page](https://github.com/aveekpatra/speek/releases) if you prefer dragging.

You need macOS 26 or later on Apple silicon. Speek asks for Microphone and Accessibility. Screen Recording is optional.

## How it works

1. Hold Fn and speak. A small glass pill at the bottom of the screen shows your voice as a scrolling waveform. Esc cancels.
2. Let go. Parakeet turns the audio into text on the Neural Engine, usually in a quarter of a second.
3. Speek tidies it, at one of three levels you pick in Models:
   - Clean. Rules remove "um", stutters and repeated words, and put back negations the recognizer lost ("the design ice ready" becomes "the design isn't ready"). Instant.
   - Refined. Apple Intelligence, the language model built into macOS, also drops false starts, keeps only the correction when you change your mind ("Tuesday, no, Wednesday" becomes "Wednesday"), fixes punctuation and follows "new paragraph" or "bullet point".
   - Polished, the default. It also fixes grammar and word choice, reading what you already typed in the same box and the message you are replying to. "I think we should" plus a spoken "goes to the gym if it dont rain" types "go to the gym if it doesn't rain." It usually adds 1 to 2 seconds and gives up after about 3, so your text is never held up.
4. The text is typed into your app, with a space or a capital letter where the text around your cursor needs one.

## The models

| Job | Model | Where it comes from |
| --- | --- | --- |
| Speech to text | NVIDIA Parakeet TDT v3 (25 languages) or v2 (English) | Downloaded once from Hugging Face, about 600 MB |
| Speech to text, other option | Apple Speech | Built into macOS, per language |
| Cleanup | Apple Intelligence | Built into macOS. Without it Speek uses the rules alone |
| Reading the screen | macOS Accessibility, plus Vision text recognition | Built into macOS |

Pick the speech model in the Models page. Nothing else is downloaded, and Speek never calls a cloud model.

## Why it gets names right

Speek reads what you are writing to when you start talking: the field, the thread around it, the website, and anything you copied a moment ago. If you allow Screen Recording, it also reads one screenshot of the window with on-device text recognition, then throws it away. Names it finds there steer the recognizer, so "Avik" comes out as "Aveek" when "Aveek" is on screen.

Fix a misheard word right after dictating and Speek learns it. The pill says "Learned" with an Undo. You can add your own words in Vocabulary.

It also keeps your words. If the language model answers a question you dictated, summarizes, or drops a sentence or a name, Speek types the rule-based cleanup instead.

## Settings worth knowing

- Double-tap the shortcut for hands-free, or use a mouse button as the trigger.
- The indicator can be the small pill or a full panel with Stop and Cancel. It sits on the bottom, top, left or right edge. On the sides the pill stands upright.
- Models has the cleanup level (Clean, Refined or Polished) and a switch for each context source.
- Show Speek in the menu bar, the Dock, or both. In the Dock, right-click the icon to start dictating.
- History keeps your last 500 dictations on this Mac, or nothing if you turn it off.

## Updates

Speek checks GitHub at launch and every 6 hours. When a new version is out, the menu bar menu and Settings show "Update to Speek x.y.z". One click downloads it, Speek closes and the new version opens. Nothing installs without that click.

From Terminal:

```bash
speek update --check     # is there a newer version?
speek update             # install it
speek update --rollback  # go back to the version before
```

Each release is signed with Ed25519. Speek refuses a download whose signature, size or SHA-256 does not match, and puts the old app back if the new one fails to start.

## Privacy

Audio, transcripts, screen text and your vocabulary stay on your Mac. Speek goes online for the one-time Parakeet download and the update check, which sends nothing about you. There are no analytics. Details in [PRIVACY.md](PRIVACY.md).

## Build from source

```bash
make build    # Debug build, installed to /Applications/Speek.app
make test     # unit tests
make release  # DMG, zip, SHA256SUMS and the signed update file in dist/
make publish  # publish dist/ as the latest GitHub release
```

[BUILDING.md](BUILDING.md) has the details, including how releases are signed.

## Credits

Speek started as a fork of [VoiceInk](https://github.com/Beingpax/VoiceInk) and has been cut down to dictation alone. Speech recognition runs on [FluidAudio](https://github.com/FluidInference/FluidAudio) with NVIDIA's Parakeet models. Licensed under GPL-3.0.
