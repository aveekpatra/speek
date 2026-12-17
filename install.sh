#!/bin/sh
# Installs Speek on macOS: the app and the `speek` command.
#
#   curl -fsSL https://raw.githubusercontent.com/aveekpatra/speek/main/install.sh | sh
#
# Optional settings:
#   SPEEK_VERSION=v0.2.0   install this release instead of the latest
#   SPEEK_ZIP=<file>       install from a package on disk, without downloading
#   GITHUB_TOKEN=<token>   read a private repository; `gh auth token` is used
#                          when the GitHub CLI is signed in
#   SPEEK_NO_OPEN=1        do not open Speek at the end
#
# After this, Speek updates itself: see "Updates" in README.md.

set -eu

REPO="aveekpatra/speek"
ASSET="Speek-macos-arm64.zip"
SUMS="SHA256SUMS"

log() {
	printf '%s\n' "$*" >&2
}

die() {
	log "speek install: $*"
	exit 1
}

[ "$(uname -s)" = "Darwin" ] || die "Speek runs on macOS only."
[ "$(uname -m)" = "arm64" ] || die "Speek needs a Mac with Apple silicon."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 26 ] || die "Speek needs macOS 26 or later; this Mac has $(sw_vers -productVersion)."

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

token=${GITHUB_TOKEN:-}
if [ -z "$token" ] && command -v gh >/dev/null 2>&1; then
	token=$(gh auth token 2>/dev/null || true)
fi

# fetch NAME OUT: downloads one file of the release. With a token it goes
# through the API, which also works while the repository is private.
fetch() {
	name=$1
	out=$2
	if [ -n "$token" ]; then
		if [ -n "${SPEEK_VERSION:-}" ]; then which="tags/$SPEEK_VERSION"; else which="latest"; fi
		curl -fsSL --retry 3 -H "Authorization: Bearer $token" \
			-H "Accept: application/vnd.github+json" \
			"https://api.github.com/repos/$REPO/releases/$which" -o "$TMP/release.json" ||
			die "could not read the release from GitHub. Check the token or the network."
		i=0
		id=""
		while name_i=$(plutil -extract "assets.$i.name" raw -o - "$TMP/release.json" 2>/dev/null); do
			if [ "$name_i" = "$name" ]; then
				id=$(plutil -extract "assets.$i.id" raw -o - "$TMP/release.json")
				break
			fi
			i=$((i + 1))
		done
		[ -n "$id" ] || die "the release has no $name."
		curl -fL --retry 3 --progress-bar -H "Authorization: Bearer $token" \
			-H "Accept: application/octet-stream" \
			"https://api.github.com/repos/$REPO/releases/assets/$id" -o "$out" ||
			die "could not download $name."
	else
		if [ -n "${SPEEK_VERSION:-}" ]; then
			base="https://github.com/$REPO/releases/download/$SPEEK_VERSION"
		else
			base="https://github.com/$REPO/releases/latest/download"
		fi
		curl -fL --retry 3 --progress-bar "$base/$name" -o "$out" ||
			die "could not download $name."
	fi
}

if [ -n "${SPEEK_ZIP:-}" ]; then
	[ -f "$SPEEK_ZIP" ] || die "no package at $SPEEK_ZIP"
	cp "$SPEEK_ZIP" "$TMP/$ASSET"
	if [ -f "$(dirname "$SPEEK_ZIP")/$SUMS" ]; then
		cp "$(dirname "$SPEEK_ZIP")/$SUMS" "$TMP/$SUMS"
	fi
else
	log "Downloading Speek..."
	fetch "$ASSET" "$TMP/$ASSET"
	fetch "$SUMS" "$TMP/$SUMS"
fi

if [ -f "$TMP/$SUMS" ]; then
	expected=$(grep " $ASSET\$" "$TMP/$SUMS" | cut -d' ' -f1)
	actual=$(shasum -a 256 "$TMP/$ASSET" | cut -d' ' -f1)
	[ -n "$expected" ] && [ "$expected" = "$actual" ] ||
		die "the package's SHA-256 does not match $SUMS. Not installing it."
	log "SHA-256 checked: $actual"
fi

ditto -x -k "$TMP/$ASSET" "$TMP/package"
[ -d "$TMP/package/Speek.app" ] || die "the package has no Speek.app."
codesign --verify --deep --strict "$TMP/package/Speek.app" 2>/dev/null ||
	die "the package's code signature does not check. Not installing it."

# A running Speek is closed so its files can be replaced. Settings, history
# and vocabulary stay as they are.
if pgrep -x Speek >/dev/null 2>&1; then
	osascript -e 'quit app id "com.aveekpatra.speek"' >/dev/null 2>&1 || true
	sleep 1
fi

dest="/Applications"
if [ ! -w "$dest" ]; then
	dest="$HOME/Applications"
	mkdir -p "$dest"
fi
rm -rf "$dest/Speek.app"
ditto "$TMP/package/Speek.app" "$dest/Speek.app"
xattr -dr com.apple.quarantine "$dest/Speek.app" 2>/dev/null || true

mkdir -p "$HOME/.local/bin"
ln -sf "$dest/Speek.app/Contents/MacOS/Speek" "$HOME/.local/bin/speek"

version=$("$HOME/.local/bin/speek" --version)
log ""
log "Speek $version is installed."
log "  app  $dest/Speek.app"
log "  cli  ~/.local/bin/speek (speek update, speek update --check)"
case ":$PATH:" in
*":$HOME/.local/bin:"*) ;;
*)
	log ""
	log "~/.local/bin is not on your PATH. Add it:"
	log "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc"
	;;
esac

if [ -z "${SPEEK_NO_OPEN:-}" ]; then
	open "$dest/Speek.app"
fi
