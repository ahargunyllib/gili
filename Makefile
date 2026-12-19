APP := build/Build/Products/Debug/Gili.app
# The latest release tag is the version, and the commit count is the build number.
VERSION := $(patsubst v%,%,$(shell git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null))
BUILD_NUMBER := $(shell git rev-list --count HEAD 2>/dev/null)
VERSIONFLAGS := $(if $(VERSION),MARKETING_VERSION=$(VERSION)) $(if $(BUILD_NUMBER),CURRENT_PROJECT_VERSION=$(BUILD_NUMBER))
XCODEBUILD := xcodebuild -project Gili.xcodeproj -scheme Gili -configuration Debug -derivedDataPath build -destination "platform=macOS,arch=arm64" $(VERSIONFLAGS) $(XCODEFLAGS)

.PHONY: build test run render install clean

build:
	$(XCODEBUILD) build -quiet

test:
	$(XCODEBUILD) test -quiet

# `make run TAB=agents` opens the island on that tab at launch, for screenshots.
# `make run SETTINGS=tabs` opens Settings on a page ("general", "tabs" or a widget id).
# `make run POP=1` shows a test pop with an action.
run: build
	@pkill -x Gili || true
	open $(APP) $(if $(TAB),--env GILI_OPEN_TAB=$(TAB)) $(if $(SETTINGS),--env GILI_OPEN_SETTINGS=$(SETTINGS)) $(if $(POP),--env GILI_TEST_POP=1)

# `make render` draws every island state with made-up data into PNG files, then quits.
# `make render OUT=<folder>` picks the folder.
render: build
	$(APP)/Contents/MacOS/Gili --render $(or $(OUT),build/renders)

# Copies the build to /Applications, so Spotlight finds it and launch at login keeps working.
install: build
	@pkill -x Gili || true
	rm -rf /Applications/Gili.app
	cp -R $(APP) /Applications/
	open /Applications/Gili.app

clean:
	rm -rf build
