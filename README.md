<p align="center">
  <img src="Speek/Assets.xcassets/AppIcon.appiconset/256-mac.png" width="96" alt="Speek icon">
</p>

<h1 align="center">Speek</h1>

<p align="center">
  <b>Talk instead of type. Speek writes it down, cleaned up, on your Mac.</b><br>
  Free and open source. No account, no cloud, no subscription.<br><br>
  <a href="https://aveekpatra.github.io/speek/"><b>aveekpatra.github.io/speek</b></a>
</p>

<p align="center">
  <a href="https://github.com/aveekpatra/speek/releases/latest"><img src="https://img.shields.io/github/v/release/aveekpatra/speek?label=release&color=3b82f6" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-111111" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-arm64-111111" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-111111" alt="GPL-3.0"></a>
</p>

<p align="center">
  <img src="docs/images/history.jpg" width="900" alt="Speek's History page: recent dictations in Messages, Slack, Mail, Claude, Notes and Zen">
</p>

Hold Fn, say what you want to write, let go. Speek types it into whatever app you are in, with the ums gone, the grammar fixed and the names spelled right.

It is an open-source alternative to Wispr Flow and Superwhisper, and every model it uses runs on your Mac. Your voice never leaves it.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/aveekpatra/speek/main/install.sh | sh
```

That one line downloads the latest release, checks its signature, puts Speek in Applications and opens it. Speek keeps itself up to date after that. If you prefer dragging an app, the DMG is on the [releases page](https://github.com/aveekpatra/speek/releases/latest).

You need macOS 26 or later on Apple silicon. Speek asks for the microphone and Accessibility, so it can hear you and type for you.

## What it feels like

<p align="center">
  <img src="docs/images/dictating.jpg" width="660" alt="The Speek pill showing your voice while you dictate into an email draft">
</p>

A small glass pill shows your voice while you talk. Let go, and the text appears where your cursor was, usually within two seconds. Some real results from Speek's test suite:

| You say | Speek types |
| --- | --- |
| Um, so I think we should, uh, we should meet on Tuesday, no wait, Wednesday at 3 pm to go over the launch plan. | So I think we should meet on Wednesday at 3 p.m. to go over the launch plan. |
| She don't know if they was coming to the party so we has to wait until they tells us. | She doesn't know if they were coming to the party, so we have to wait until they tell us. |
| *(after "I think we should" in the same box)* goes to the gym after work if it don't rain | go to the gym after work if it doesn't rain. |
| *(replying to "is the annual plan too cheap?")* Yeah I looked at it um I think you're right the annual plan should be more like $200 a year not $150. | Yeah, I looked at it. I think you're right. The annual plan should be more like $200 a year, not $150. |
| We should move the launch to next month because the design ice ready | We should move the launch to next month because the design isn't ready. |

## Why it gets it right

**It reads what you are replying to.** When you start talking, Speek reads the text already in the box, the message or thread around it, the website, and anything you just copied. It uses that to spell names, to fix grammar so your new words fit what you already typed, and to pick the right word when the recognizer mishears one. If you allow Screen Recording, it also reads one screenshot of the window on device, for apps that hide their text, then throws it away.

**It learns from you.** Fix a misheard word right after dictating and Speek remembers it. Add your own words and names in Vocabulary.

**It never speaks for you.** If the language model answers a question you dictated, summarizes, swaps a name or drops a sentence, Speek ignores it and types your own words, cleaned by rules. A slow model never holds you up either: after about three seconds Speek types without it.

## Everything runs on your Mac

<p align="center">
  <img src="docs/images/models.jpg" width="900" alt="Speek's Models page: Parakeet v3, Parakeet v2 or Apple Speech, and cleanup set to Polished">
</p>

| Step | Model | Where it comes from |
| --- | --- | --- |
| Hearing you | NVIDIA Parakeet v3 (25 languages) or v2 (English) | Downloaded once, about 500 MB |
| Hearing you, other option | Apple Speech | Built into macOS |
| Cleaning up | Apple Intelligence | Built into macOS |
| Reading the screen | Accessibility and Vision text recognition | Built into macOS |

Pick how much Speek changes in Models:

- **Clean** removes ums, stutters and repeated words. Instant.
- **Refined** also drops false starts and keeps only your correction when you change your mind.
- **Polished**, the default, also fixes grammar and word choice using what is on screen. It usually adds one to two seconds.

Speek goes online for two things only: the one-time Parakeet download, and checking GitHub for updates. No analytics, nothing about you. Details in [PRIVACY.md](PRIVACY.md).

## Make it yours

- Hold Fn to talk, or double-tap it for hands-free. A mouse button works too.
- Show the pill or a larger panel, at the bottom, top, left or right of the screen.
- Keep Speek in the menu bar, the Dock, or both.
- Search, copy and export your history, or turn it off.

## Updates

Speek checks for a new version when it opens and every six hours. When one is out, click Update and Speek restarts as the new version. From Terminal:

```bash
speek update --check     # is there a newer version?
speek update             # install it
speek update --rollback  # go back to the version before
```

Every release is signed. Speek refuses a download that does not match, and puts the old version back if the new one fails to start.

## Build from source

```bash
make build    # Debug build, installed to /Applications/Speek.app
make test     # unit tests
make release  # DMG, zip, checksums and the signed update file in dist/
make publish  # publish dist/ as the latest GitHub release
```

[BUILDING.md](BUILDING.md) has the details.

## Credits

Speek started as a fork of [VoiceInk](https://github.com/Beingpax/VoiceInk) and has been cut down to dictation alone. Speech recognition runs on [FluidAudio](https://github.com/FluidInference/FluidAudio) with NVIDIA's Parakeet models. Licensed under GPL-3.0.
