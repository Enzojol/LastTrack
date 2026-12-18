# Thin wrappers over the scripts in scripts/. `make help` lists the targets.

.PHONY: help build test app install uninstall preview screenshots check-version test-scripts release-zip clean

help:
	@echo "make build          debug build of every target (swift build)"
	@echo "make test           run the test suite (swift test)"
	@echo "make app            build/Last Track.app, ad hoc signed; builds with the Command Line Tools too, with the classic icon only (see scripts/build-app.sh for CODESIGN_IDENTITY, NOTARIZE)"
	@echo "make install        install for the current user (scripts/install.sh)"
	@echo "make uninstall      remove it again (scripts/uninstall.sh; ARGS=--purge and the like)"
	@echo "make preview        render the popover from sample data to build/preview.png"
	@echo "make screenshots    capture the README screenshots on screen into docs/images (needs make app, python3 with Pillow, a screen and Screen Recording permission for the terminal)"
	@echo "make check-version  fail when the source, the bundle and the CLI disagree on the version"
	@echo "make test-scripts   test the scripts in scripts/ and check the skill and manifests (no build, no Xcode)"
	@echo "make release-zip    dist/<name>-<version>.zip and dist/SHA256SUMS (never tags or uploads)"
	@echo "make clean          remove build/, dist/ and .build/"

build:
	swift build

test:
	swift test

app:
	scripts/build-app.sh

install:
	scripts/install.sh $(ARGS)

uninstall:
	scripts/uninstall.sh $(ARGS)

preview:
	scripts/preview.sh

screenshots:
	scripts/make-screenshots.sh

check-version:
	scripts/check-version.sh

test-scripts:
	scripts/test-check-icon.sh
	scripts/check-skill.sh
	scripts/check-manifests.sh
	scripts/test-check-skill.sh
	scripts/test-release-scripts.sh
	scripts/check-safety-doc.sh
	scripts/check-readme-parity.sh
	scripts/test-check-docs.sh
	scripts/test-evals.sh
	scripts/test-guard-arm.sh

release-zip:
	scripts/release.sh

clean:
	rm -rf build dist .build
