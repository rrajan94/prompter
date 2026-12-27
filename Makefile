APP  := build/NotchPrompter.app
BIN  := $(APP)/Contents/MacOS/NotchPrompter

# From the macOS 27 SDK on, SwiftUI's @State needs a compiler plugin that the
# Command Line Tools may not include. If it is missing, build with the newest
# installed SDK older than 27. Setting SDKROOT yourself overrides this.
ifndef SDKROOT
DEV := $(shell xcode-select -p 2>/dev/null)
ifneq (,$(findstring CommandLineTools,$(DEV)))
ifeq (,$(wildcard $(DEV)/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib))
OLD_SDK := $(shell ls $(DEV)/SDKs | sed -n 's/^MacOSX\([0-9][0-9.]*\)\.sdk$$/\1/p' | awk -F. '$$1 < 27' | sort -V | tail -1)
ifneq (,$(OLD_SDK))
export SDKROOT := $(DEV)/SDKs/MacOSX$(OLD_SDK).sdk
endif
endif
endif
endif

.PHONY: build run stop test clean icon install

build:
	swift build -c release
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp Resources/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	cp .build/release/NotchPrompter $(BIN)
	codesign --force --sign - $(APP)

# Quits a running copy first (it saves on quit), then launches the new one.
run: build stop
	open $(APP)

stop:
	@if pkill -x NotchPrompter; then \
	  for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -x NotchPrompter >/dev/null || break; sleep 0.2; done; fi

# Copies the app to Applications, replacing an older copy, and launches it.
install: build stop
	rm -rf /Applications/NotchPrompter.app
	cp -R $(APP) /Applications/
	open /Applications/NotchPrompter.app

# Redraws Resources/AppIcon.icns and docs/icon.png. Only needed after editing make-icon.swift.
icon:
	mkdir -p build
	swift Resources/make-icon.swift build/AppIcon.iconset
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
	cp build/AppIcon.iconset/icon_128x128@2x.png docs/icon.png

# In-process checks. Uses a temporary library and temporary settings, never yours.
test: build
	@for g in library share hover scroll look editor; do $(BIN) --self-test $$g & p="$$p $$!"; done; \
	  r=0; for x in $$p; do wait $$x || r=1; done; exit $$r

clean:
	rm -rf .build build
