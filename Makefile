# Speek: on-device dictation for macOS.
#
#   make build    Debug build signed with the stable "Speek Dev Signing" identity and
#                 installed to /Applications (permissions survive rebuilds).
#   make test     Unit tests.
#   make e2e AUDIO=<folder of 16 kHz .wav clips>
#                 The real pipeline (Parakeet + Apple Intelligence) on recorded speech.
#   make release  The release files in dist/: the DMG, Speek-macos-arm64.zip, SHA256SUMS,
#                 and update-macos-arm64.json signed with ~/.config/speek/update-key.
#                 (make dmg is the same.)
#   make publish  Publish dist/ as the latest GitHub release v<version>. Installed
#                 copies then offer the update; install.sh installs it.
#   make install-cli
#                 Link the installed app's command line tool as ~/.local/bin/speek
#                 (speek update, speek update --check, speek update --rollback).
#   make clean    Remove build products.

TEST_FLAGS := -configuration Debug -destination 'platform=macOS' \
	-derivedDataPath "$(CURDIR)/.local-test-build" \
	CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES \
	DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" ENABLE_TESTABILITY=YES \
	CODE_SIGN_ENTITLEMENTS="$(CURDIR)/Speek/Speek.local.entitlements"

APP_BUNDLE_ID := com.aveekpatra.speek
# Release signing: a Developer ID set as DIST_IDENTITY in an untracked Makefile.local.
# Without one, scripts/make-dmg.sh signs with "Speek Dev Signing", the identity dev
# builds use, so updates keep the Microphone and Accessibility grants.
-include Makefile.local
DIST_IDENTITY ?=

.PHONY: build test e2e dmg release publish install-cli clean help

build:
	./scripts/dev-build.sh

test:
	xcodebuild test -project Speek.xcodeproj -scheme Speek -skip-testing:SpeekUITests $(TEST_FLAGS)

e2e:
	TEST_RUNNER_SPEEK_E2E_AUDIO="$(AUDIO)" xcodebuild test -project Speek.xcodeproj -scheme Speek \
		-only-testing:SpeekTests/PipelineE2ETests $(TEST_FLAGS)

dmg:
	@DIST_IDENTITY="$(DIST_IDENTITY)" APP_BUNDLE_ID="$(APP_BUNDLE_ID)" ./scripts/make-dmg.sh

release: dmg

publish:
	./scripts/publish.sh

install-cli:
	mkdir -p $(HOME)/.local/bin
	ln -sf /Applications/Speek.app/Contents/MacOS/Speek $(HOME)/.local/bin/speek

clean:
	rm -rf .local-build .local-test-build dist

help:
	@sed -n '1,17p' Makefile
