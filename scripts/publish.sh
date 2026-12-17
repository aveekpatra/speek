#!/bin/zsh
# Publishes what `make release` built as the GitHub release v<version>, marked
# latest, so installed copies see the update and install.sh installs it.
#
#   make publish
#
# Needs the GitHub CLI signed in. Refuses to publish when a file is missing,
# the signed update file names another version, or the tag already exists.
set -euo pipefail
cd "${0:A:h}/.."

REPO="aveekpatra/speek"
DIST="$PWD/dist"

VERSION=$(xcodebuild -project Speek.xcodeproj -scheme Speek -configuration Release -showBuildSettings 2>/dev/null \
  | awk -F'= ' '/ MARKETING_VERSION /{print $2; exit}')
[[ -n $VERSION ]] || { print -u2 "Could not read MARKETING_VERSION."; exit 1; }

FILES=("$DIST/Speek-$VERSION.dmg" "$DIST/Speek-macos-arm64.zip" "$DIST/SHA256SUMS" "$DIST/update-macos-arm64.json")
for file in $FILES; do
  [[ -f $file ]] || { print -u2 "Missing $file. Run make release first."; exit 1; }
done

signed=$(plutil -extract version raw -o - "$DIST/update-macos-arm64.json")
[[ $signed == "$VERSION" ]] || { print -u2 "update-macos-arm64.json is for $signed, the project is $VERSION. Run make release again."; exit 1; }
(cd "$DIST" && shasum -a 256 -c SHA256SUMS >/dev/null) || { print -u2 "SHA256SUMS does not match the files in dist/. Run make release again."; exit 1; }

if gh release view "v$VERSION" -R "$REPO" >/dev/null 2>&1; then
  print -u2 "v$VERSION is already released. Raise MARKETING_VERSION first."
  exit 1
fi

gh release create "v$VERSION" $FILES -R "$REPO" --latest \
  --title "Speek $VERSION" \
  --notes "Install: \`curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | sh\`. Installed copies offer this update on their own."
print "Published Speek $VERSION: https://github.com/$REPO/releases/tag/v$VERSION"
