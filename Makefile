SHELL := /bin/bash -o pipefail

.PHONY: setup hooks build test lint format format-check check install

setup:
	brew bundle --file=Brewfile
	$(MAKE) hooks

hooks:
	git config core.hooksPath .githooks

build:
	swift build

test:
	swift test

lint:
	swiftlint lint --strict --quiet

format:
	swiftformat .

format-check:
	swiftformat --lint .

check: format-check lint test

install:
	./install.sh
