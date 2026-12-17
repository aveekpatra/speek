# Building Speek

## Requirements

- macOS 26 or later, Apple silicon
- Xcode 26 or later

Swift packages resolve automatically: FluidAudio (Parakeet speech recognition) is the only dependency. `Vendor/MediaRemoteAdapter` (media pause) is checked in.

## Build and install

```bash
make build
```

Builds Debug, signs with the stable "Speek Dev Signing" identity, and installs to `/Applications/Speek.app`, so macOS keeps the Microphone, Accessibility, and Screen Recording grants across rebuilds. Import `~/Speek-Dependencies/speek-dev-signing/speek-dev.p12` into the login keychain once (password: speek).

## Tests

```bash
make test
```

Unit tests for cleanup, vocabulary, the refinement guard, and term extraction.

```bash
make e2e AUDIO=/path/to/clips
```

Runs the real pipeline (Parakeet, then Apple Intelligence) on every 16 kHz `.wav` in the folder and prints what was heard, cleaned, and refined. Make clips with `say -o clip.wav --file-format=WAVE --data-format=LEI16@16000 "..."`. Downloads the speech model on first run.

## Distribution

```bash
make dmg
```

Builds `dist/Speek-<version>.dmg`, `dist/Speek-macos-arm64.zip` (the same signed app) and `dist/update-macos-arm64.json`. Set `DIST_IDENTITY` in an untracked `Makefile.local` for a Developer ID build; see `scripts/make-dmg.sh`.

### Publishing an update

1. Raise `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in the project, and push to `main`: the one-line installer is read from `main`.
2. `make release`. It builds the DMG and `Speek-macos-arm64.zip`, writes `SHA256SUMS`, and signs `update-macos-arm64.json` with the private key in `~/.config/speek/update-key` (or `SPEEK_UPDATE_KEY`). Back that key up: without it, installed copies cannot update.
3. `make publish`. It checks the files match the project version and creates the GitHub release `v<version>` with all four, marked latest. Installed copies then offer the update; `install.sh` installs it.

Installed copies find the update at `releases/latest/download/update-macos-arm64.json` and the zip at `releases/download/v<version>/Speek-macos-arm64.zip`. Sign every release with the same code signing identity, or macOS asks for Microphone and Accessibility again.

To trust a new key, run `Speek release keygen --key <new path>`, add the printed public key next to the old one in `SpeekUpdate.keys`, and ship one release signed with the old key before switching.

To try an update locally, serve a folder with both files and point Speek at it: `SPEEK_UPDATE_URL=http://127.0.0.1:8765 speek update`.
