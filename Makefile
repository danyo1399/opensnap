PROJECT      := OpenSnap.xcodeproj
SCHEME       := OpenSnap
PACKAGE      := Packages/OpenSnapKit
DERIVED_DATA := build/DerivedData
APP          := $(DERIVED_DATA)/Build/Products/Debug/OpenSnap.app

.PHONY: help bootstrap generate open build run install test test-core coverage release clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Install XcodeGen and create Config/Local.xcconfig
	@command -v xcodegen >/dev/null || brew install xcodegen
	@test -f Config/Local.xcconfig || (cp Config/Local.xcconfig.example Config/Local.xcconfig && \
		echo "Created Config/Local.xcconfig — optionally set OPENSNAP_DEVELOPMENT_TEAM in it (see the comments).")

generate: ## Generate OpenSnap.xcodeproj from project.yml
	xcodegen generate

open: generate ## Generate and open the project in Xcode
	open $(PROJECT)

build: generate ## Build the Debug app
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' -derivedDataPath $(DERIVED_DATA) build

run: build ## Build and launch the Debug app
	open $(APP)

install: build ## Install to /Applications (fixed path keeps TCC permissions stable across rebuilds)
	@osascript -e 'quit app "OpenSnap"' 2>/dev/null || true
	@sleep 1
	@ditto $(APP) /Applications/OpenSnap.app
	@echo "Installed /Applications/OpenSnap.app"
	@open /Applications/OpenSnap.app

test: ## Run all OpenSnapKit tests (macOS)
	swift test --package-path $(PACKAGE)

test-core: ## Run only the platform-independent core tests (also works on Linux)
	swift test --package-path $(PACKAGE) --filter OpenSnapCoreTests

coverage: ## Run package tests with code coverage and print a report
	swift test --package-path $(PACKAGE) --enable-code-coverage
	scripts/coverage.sh

release: ## Build a Release DMG: make release [VERSION=1.2.0] [SIGNING_IDENTITY="Developer ID Application: …"] [NOTARY_KEYCHAIN_PROFILE=…]
	scripts/release/package.sh "$(VERSION)" "$(or $(BUILD_NUMBER),1)"

clean: ## Remove build output and the generated project
	rm -rf build $(PROJECT) $(PACKAGE)/.build
