# Speek privacy policy

Last updated: 2026-12-17

Speek is an on-device dictation app for macOS. It is an open-source personal app; there is no Speek server and no Speek account.

## What Speek accesses

- **Your voice.** Audio is recorded only while you hold the dictation shortcut (or during a hands-free dictation) and is transcribed on your Mac by the Parakeet model. The recording is deleted right after transcription.
- **The text around your cursor and the focused window.** At the start of a dictation, Speek reads the text near your cursor and, if you allow Screen Recording, recognizes text in the focused window with on-device OCR. This is used only to spell names and terms correctly in that dictation and is not stored.
- **Apple Intelligence.** Refined cleanup uses the on-device Apple Intelligence model through Apple's FoundationModels framework. Nothing is sent to a server.

## What Speek stores

Everything Speek keeps stays on your Mac: settings, your vocabulary, and your dictation history (up to 500 entries, and only if history is on). Delete it by removing `~/Library/Application Support/com.aveekpatra.speek` and Speek's preferences.

## Network

Speek uses the network for two things: the one-time download of the speech models from Hugging Face, and the update check. At launch and every 6 hours Speek asks GitHub for the latest release's update file, and downloads the new version only when you click Update. These are plain downloads; GitHub sees your IP address, as with any web request, and Speek sends nothing about you. Speek collects no analytics.

## Contact

aveekpatra2004@gmail.com
