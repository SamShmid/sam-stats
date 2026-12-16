# Local-only fork build. No downloads.
# No build machine path may end up in the binaries: #file is Module/File.swift
# (ConciseMagicFile) and debug symbols are stripped from the shipped binaries
# (they stay in the dSYMs). The public release scan checks this.
# make all       -> ad-hoc signed (no Apple identity)
# make release   -> Developer ID signed with SIGN_IDENTITY / TEAM_ID from the login keychain

APP = Stats
BUILD_PATH = $(PWD)/build
DIST_PATH = $(PWD)/dist
APP_PATH = $(BUILD_PATH)/Build/Products/Release/Sam-stats.app
VERSION = $(shell /usr/libexec/PlistBuddy -c "print :objects:9A141107229E721200D29793:buildSettings:MARKETING_VERSION" "$(PWD)/Stats.xcodeproj/project.pbxproj")
SAMSTATS_BUILD ?= 0
ZIP_PATH = $(DIST_PATH)/Sam-stats-$(VERSION).zip

.PHONY: stamp all release audit test-smc test build sign sign-devid verify package clean

all: audit test-smc build sign verify package

release: audit test-smc build sign-devid verify package

audit:
	python3 audit/local_only_audit.py

test-smc:
	python3 Kit/scripts/run-smc-tests.py

# the Xcode Tests target's unit tests, without a test host (see the script)
test:
	sh scripts/run-unit-tests.sh

build:
	xcodebuild -quiet -project Stats.xcodeproj -scheme $(APP) -configuration Release \
		-derivedDataPath "$(BUILD_PATH)" CODE_SIGNING_ALLOWED=NO \
		'OTHER_SWIFT_FLAGS=$$(inherited) -enable-upcoming-feature ConciseMagicFile' \
		DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging \
		build
	rm -rf "$(APP_PATH)"
	mv "$(BUILD_PATH)/Build/Products/Release/$(APP).app" "$(APP_PATH)"

sign:
	sh scripts/adhoc-sign.sh "$(APP_PATH)"

stamp:
	/usr/libexec/PlistBuddy -c "Delete :SamStatsBuild" "$(APP_PATH)/Contents/Info.plist" 2>/dev/null || true
	/usr/libexec/PlistBuddy -c "Add :SamStatsBuild integer $(SAMSTATS_BUILD)" "$(APP_PATH)/Contents/Info.plist"

sign-devid:
	sh scripts/devid-sign.sh "$(APP_PATH)"

verify:
	sh scripts/verify-bundle.sh "$(APP_PATH)"

package:
	mkdir -p "$(DIST_PATH)"
	rm -f "$(ZIP_PATH)"
	ditto -c -k --keepParent "$(APP_PATH)" "$(ZIP_PATH)"
	shasum -a 256 "$(ZIP_PATH)"

clean:
	rm -rf "$(BUILD_PATH)" "$(DIST_PATH)"
