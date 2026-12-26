IOS_DIR := ios
IOS_PROJECT := $(IOS_DIR)/Personal.xcodeproj
IOS_SCHEME := Personal
IOS_SIM_NAME ?= Personal-PA01-Verify
IOS_SIM_DEVICE_TYPE ?= com.apple.CoreSimulator.SimDeviceType.iPhone-17e
IOS_SIM_RUNTIME ?= com.apple.CoreSimulator.SimRuntime.iOS-26-5
IOS_DERIVED_DATA ?= /private/tmp/personal-pa01-derived-data
IOS_BUNDLE_ID := local.personal.app

.PHONY: ios-ensure-sim ios-generate ios-build ios-test-unit ios-test-ui ios-perf-release verify-ios ios-demo

ios-ensure-sim:
	@UDID=$$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"); \
	if [ -z "$$UDID" ]; then \
		UDID=$$(xcrun simctl create "$(IOS_SIM_NAME)" "$(IOS_SIM_DEVICE_TYPE)" "$(IOS_SIM_RUNTIME)"); \
		echo "Created isolated simulator $(IOS_SIM_NAME) ($$UDID)"; \
	else \
		echo "Using isolated simulator $(IOS_SIM_NAME) ($$UDID)"; \
	fi; \
	xcrun simctl boot "$$UDID" 2>/dev/null || true; \
	xcrun simctl bootstatus "$$UDID" -b

ios-generate:
	@xcodegen generate --spec $(IOS_DIR)/project.yml --project $(IOS_DIR)

ios-build: ios-generate ios-ensure-sim
	@UDID=$$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"); \
	xcodebuild build \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		CODE_SIGNING_ALLOWED=NO

ios-test-unit: ios-generate ios-ensure-sim
	@UDID=$$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"); \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		-only-testing:PersonalTests \
		CODE_SIGNING_ALLOWED=NO

ios-test-ui: ios-generate ios-ensure-sim
	@UDID=$$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"); \
	xcrun simctl ui "$$UDID" content_size large; \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		-only-testing:PersonalUITests/PersonalOfflineUITests/testAC1_OfflineMultilineSaveAndKillRestartDetailVerbatim \
		-only-testing:PersonalUITests/PersonalOfflineUITests/testAC2_BlankRejectedAndIntentionalRepeatCreatesTwoEntries \
		-only-testing:PersonalUITests/PersonalOfflineUITests/testAC3_DiskWriteFailurePreservesDraftAndRetryPersistsOnce \
		CODE_SIGNING_ALLOWED=NO && \
	(xcrun simctl ui "$$UDID" content_size accessibility-extra-extra-large; \
	xcodebuild test-without-building \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		-only-testing:PersonalUITests/PersonalOfflineUITests/testAC4_AccessibilityExtraExtraLargeSubmitAndVoiceOverStatus \
		CODE_SIGNING_ALLOWED=NO; \
	RC=$$?; \
	xcrun simctl ui "$$UDID" content_size large; \
	exit $$RC)

ios-perf-release: ios-generate ios-ensure-sim
	@UDID=$$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"); \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Release \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)-release" \
		-only-testing:PersonalPerfTests \
		CODE_SIGNING_ALLOWED=NO

verify-ios: ios-test-unit ios-test-ui ios-perf-release

ios-demo: ios-build
	@UDID=$$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"); \
	APP_PATH="$(IOS_DERIVED_DATA)/Build/Products/Debug-iphonesimulator/Personal.app"; \
	open -a Simulator --args -CurrentDeviceUDID "$$UDID"; \
	xcrun simctl install "$$UDID" "$$APP_PATH"; \
	xcrun simctl terminate "$$UDID" "$(IOS_BUNDLE_ID)" 2>/dev/null || true; \
	xcrun simctl launch "$$UDID" "$(IOS_BUNDLE_ID)"
