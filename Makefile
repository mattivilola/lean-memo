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

CODESIGN_IDENTITY ?= Developer ID Application: Matti Vilola (MM233FKU38)
export VERSION CODESIGN_IDENTITY

# OFFICIAL=1 builds the official, licence-enforcing flavour; the default is the community build.
ifeq ($(OFFICIAL),1)
export LEANMEMO_OFFICIAL_BUILD := 1
else
unexport LEANMEMO_OFFICIAL_BUILD
endif

.PHONY: help build run test

help:
	@printf '%s\n' \
	  'build    Build and sign the local development app' \
	  'run      Build and open the local development app' \
	  'test     Run the Swift core tests' \
	  '' \
	  'Add OFFICIAL=1 to build, run or test the official (licence-enforcing) flavour.'

build:
	./script/build_and_run.sh --build-only

run:
	./script/build_and_run.sh run

test:
	./script/build_and_run.sh --test
