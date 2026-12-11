APP := build/Build/Products/Debug/Gili.app
XCODEBUILD := xcodebuild -project Gili.xcodeproj -scheme Gili -configuration Debug -derivedDataPath build -destination "platform=macOS,arch=arm64" $(XCODEFLAGS)

.PHONY: build test run clean

build:
	$(XCODEBUILD) build -quiet

test:
	$(XCODEBUILD) test -quiet

run: build
	-pkill -x Gili
	open $(APP)

clean:
	rm -rf build
