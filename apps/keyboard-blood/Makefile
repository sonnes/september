# September Keyboard in Blood. README.md describes each target.

BLOOD ?= $(HOME)/.blood/bin/blood
SWIFT_APP := ../keyboard
KIT := $(SWIFT_APP)/Sources/SeptemberKit/Resources
NAME := September Keyboard Blood
APP := .build/$(NAME).app
BINARY := .build/keyboard
SNAPSHOT_DIR ?= .build/snapshots
IDENTITY ?= $(shell security find-identity -v -p codesigning 2>/dev/null | grep -o '"Developer ID Application[^"]*"' | head -1 | tr -d '"')
SWIFT_LIB := pkg/mac/vendor/lib/libmacintelligence.a
WRITE_LIB := pkg/write/vendor/lib/libwritebridge.a
SWIFT_LIBS := $(SWIFT_LIB) $(WRITE_LIB)

.PHONY: all binary app snapshots test check lint clean

all: app

# Apple Intelligence has only a Swift interface, so a small Swift library
# comes before the first Blood command.
$(SWIFT_LIB): pkg/mac/swift/build.sh pkg/mac/swift/Intelligence.swift
	pkg/mac/swift/build.sh

# Write is Swift: SeptemberKit from the sources of the Swift app, and a bridge.
$(WRITE_LIB): $(wildcard pkg/write/swift/*) $(shell find $(SWIFT_APP)/Sources/SeptemberKit -name '*.swift')
	pkg/write/swift/build.sh

binary: $(SWIFT_LIBS)
	@mkdir -p .build
	$(BLOOD) build app.main -o $(BINARY)

app: binary
	rm -rf ".build/September Keyboard Blood.app"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp $(BINARY) "$(APP)/Contents/MacOS/Keyboard"
	cp resources/Info.plist "$(APP)/Contents/Info.plist"
	cp $(SWIFT_APP)/Resources/AppIcon.icns "$(APP)/Contents/Resources/AppIcon.icns"
	cp -R $(KIT)/Panels $(KIT)/Accents $(KIT)/Context "$(APP)/Contents/Resources/"
	codesign --force --options runtime --timestamp=none \
		--entitlements $(SWIFT_APP)/Resources/Keyboard.entitlements \
		--sign "$(if $(IDENTITY),$(IDENTITY),-)" "$(APP)"
	@echo "built $(abspath .build)/$(NAME).app"

# Each picture has the name of the picture of the Swift app that it matches.
snapshots: binary
	@mkdir -p $(SNAPSHOT_DIR)
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-rainbow.png
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-mono.png --mono
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-light.png --light
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-keys-64.png --light --key-size 64
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-keys-88.png --light --key-size 88
	for mode in talk clipboard mine shortcuts command; do \
		$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-$$mode.png --$$mode || exit 1; \
		$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-$$mode-light.png --light --$$mode || exit 1; \
	done
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-write.png --write
	$(BINARY) --snapshot $(SNAPSHOT_DIR)/keyboard-write-light.png --light --write
	rm -rf .build/documents
	mkdir -p .build/documents
	cp pkg/write/samples/*.md .build/documents/
	touch -A 000100 ".build/documents/Release notes.md"
	for screen in write desk; do \
		name=$$([ $$screen = desk ] && echo desk || echo paper); \
		$(BINARY) --snapshot $(SNAPSHOT_DIR)/write-$$name.png --$$screen --documents .build/documents || exit 1; \
		$(BINARY) --snapshot $(SNAPSHOT_DIR)/write-$$name-light.png --light --$$screen --documents .build/documents || exit 1; \
	done
	for page in voice speech predictions clipboard "my panel" typing look accessibility; do \
		name=settings-$$(echo $$page | tr ' ' '-'); \
		$(BINARY) --snapshot $(SNAPSHOT_DIR)/$$name.png --settings "$$page" || exit 1; \
		$(BINARY) --snapshot $(SNAPSHOT_DIR)/$$name-light.png --light --settings "$$page" || exit 1; \
	done

test: $(SWIFT_LIBS)
	$(BLOOD) test

check: $(SWIFT_LIBS)
	$(BLOOD) check --all-errors

lint: $(SWIFT_LIBS)
	$(BLOOD) lint

clean:
	rm -rf .build
