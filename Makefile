.PHONY: setup dev dev-macos dev-ios dev-server check test test-server test-core test-push release release-macos release-ios release-server project

IOS_SIM ?= iPhone 17 Pro
DERIVED := $(CURDIR)/build/DerivedData
XCODEBUILD := xcodebuild -quiet -project apple/Tally.xcodeproj -derivedDataPath $(DERIVED)

setup:
	@command -v go >/dev/null || { echo "Install Go first."; exit 1; }
	@command -v xcodegen >/dev/null || { echo "Install xcodegen first."; exit 1; }
	@command -v swiftformat >/dev/null || { echo "Install swiftformat first."; exit 1; }
	git config core.hooksPath .githooks
	cd server && go mod download
	$(MAKE) project

project:
	xcodegen generate --spec apple/project.yml --quiet

dev: dev-macos

dev-macos: project
	$(XCODEBUILD) -scheme Tally -configuration Debug -destination 'platform=macOS' build
	mkdir -p build/dev-data
	TALLY_DATA_DIR=$(CURDIR)/build/dev-data $(DERIVED)/Build/Products/Debug/Tally.app/Contents/MacOS/Tally

dev-ios: project
	$(XCODEBUILD) -scheme TallyMobile -configuration Debug -destination 'platform=iOS Simulator,name=$(IOS_SIM)' build
	xcrun simctl bootstatus '$(IOS_SIM)' -b
	open -a Simulator
	xcrun simctl install '$(IOS_SIM)' $(DERIVED)/Build/Products/Debug-iphonesimulator/Tally.app
	xcrun simctl launch '$(IOS_SIM)' org.weisssolutions.tally

dev-server:
	mkdir -p build/dev-data
	cd server && go run ./cmd/tally-server -db ../build/dev-data/server.sqlite

check:
	./scripts/check.sh

test:
	$(MAKE) -j3 test-server test-core test-push

test-server:
	cd server && go test -race ./...

test-core:
	cd apple/Packages/TallyCore && swift test

test-push:
	cd push-relay && node --test src/*.test.js

release: release-macos

release-macos release-ios release-server: release-%:
	@test -n "$(VERSION)" || { echo "Say which version: make $@ VERSION=1.2.3"; exit 1; }
	./scripts/release.sh $* $(VERSION)
