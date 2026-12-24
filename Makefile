APP  := build/NotchPrompter.app
BIN  := $(APP)/Contents/MacOS/NotchPrompter

.PHONY: build run stop test clean

build:
	swift build -c release
	mkdir -p $(APP)/Contents/MacOS
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp .build/release/NotchPrompter $(BIN)
	codesign --force --sign - $(APP)

# Quits a running copy first (it saves on quit), then launches the new one.
run: build stop
	open $(APP)

stop:
	@if pkill -x NotchPrompter; then \
	  for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -x NotchPrompter >/dev/null || break; sleep 0.2; done; fi

# In-process checks. Uses a temporary library and temporary settings, never yours.
test: build
	@for g in library hover scroll look editor; do $(BIN) --self-test $$g & p="$$p $$!"; done; \
	  r=0; for x in $$p; do wait $$x || r=1; done; exit $$r

clean:
	rm -rf .build build
