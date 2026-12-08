# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later

.DEFAULT_GOAL := help

override VERSION_FILE := $(strip $(shell cat VERSION 2>/dev/null))
VERSION ?= $(VERSION_FILE)

ifeq ($(VERSION_FILE),)
$(error VERSION file is missing or empty)
endif
ifneq ($(VERSION),$(VERSION_FILE))
$(error VERSION=$(VERSION) must match VERSION file ($(VERSION_FILE)); update VERSION in source first)
endif

PYTHON ?= python3
CODESIGN_IDENTITY ?= Developer ID Application: Matti Vilola (MM233FKU38)
NOTARY_KEYCHAIN_PROFILE ?= lean-vs-code
SPARKLE_KEYCHAIN_ACCOUNT ?= LeanMemo
export VERSION CODESIGN_IDENTITY NOTARY_KEYCHAIN_PROFILE SPARKLE_KEYCHAIN_ACCOUNT

# OFFICIAL=1 builds the official, licence-enforcing flavour; the default is the community build.
ifeq ($(OFFICIAL),1)
export LEANMEMO_OFFICIAL_BUILD := 1
else
unexport LEANMEMO_OFFICIAL_BUILD
endif

.PHONY: help build run test doctor bump release publish install

help:
	@printf '%s\n' \
	  'build    Build and sign the local development app' \
	  'run      Build and open the local development app' \
	  'test     Run the release-script tests and the Swift tests' \
	  'doctor   Check the release tools, signing identity, notary profile, GitHub login and Sparkle key' \
	  'bump     Start the next release from the changelog: make bump PART=patch (or minor)' \
	  'release  Build the official app, sign, notarize, staple and stage the DMG and appcast' \
	  'publish  Upload the staged release to a GitHub draft, verify it, then publish it' \
	  'install  Install the staged app at /Applications (refuses while Lean Memo runs)' \
	  '' \
	  'Add OFFICIAL=1 to build, run or test the official (licence-enforcing) flavour.'

build:
	./script/build_and_run.sh --build-only

run:
	./script/build_and_run.sh run

test:
	$(PYTHON) script/test_release.py
	./script/build_and_run.sh --test

doctor:
	$(PYTHON) script/release.py doctor --version "$(VERSION)"

# Patch and minor are the default. A major bump needs the owner's explicit request: make bump PART=major MAJOR=yes.
bump:
	@test -n "$(PART)" || { echo 'Usage: make bump PART=patch|minor' >&2; exit 2; }
	$(PYTHON) script/bump_version.py $(PART) $(if $(filter yes,$(MAJOR)),--yes-major)

release:
	$(PYTHON) script/release.py release --version "$(VERSION)"

publish:
	$(PYTHON) script/release.py publish --version "$(VERSION)"

install:
	$(PYTHON) script/release.py install --version "$(VERSION)"
