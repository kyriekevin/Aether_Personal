IOS_DIR := ios
IOS_PROJECT := $(IOS_DIR)/Personal.xcodeproj
IOS_SCHEME := Personal
IOS_SIM_NAME ?= Personal-PA01-Verify
IOS_SIM_DEVICE_TYPE ?= com.apple.CoreSimulator.SimDeviceType.iPhone-17e
IOS_SIM_RUNTIME ?= com.apple.CoreSimulator.SimRuntime.iOS-26-5
IOS_WORKTREE_HASH := $(shell printf '%s' "$(CURDIR)" | shasum -a 256 | cut -c1-12)
IOS_DERIVED_DATA ?= /private/tmp/personal-pa01-derived-data-$(IOS_WORKTREE_HASH)
IOS_BUNDLE_ID := local.personal.app
IOS_DEVICEHUB_APP ?= /Applications/Xcode.app/Contents/Applications/DeviceHub.app
IOS_AX5_TEST := PersonalUITests/PersonalOfflineUITests/testAC4_AccessibilityExtraExtraLargeSubmitAndVoiceOverStatus
IOS_PA04_AX_TEST := PersonalUITests/TimelineHistoryUITests/testAC3_AccessibilityLargeTextKeepsPrimaryActionsUsable
IOS_PA29_AX_TEST := PersonalUITests/PhotoReviewUITests/testAX_LargeTextDarkModePrimaryActionsUsable
IOS_PA06_AX_LIGHT_TEST := PersonalUITests/QuickCoffeeUITests/testAX_LargeTextQuickCoffeeUsable
IOS_PA06_AX_DARK_TEST := PersonalUITests/QuickCoffeeUITests/testAX_LargeTextDarkModeQuickCoffeeUsable
IOS_PA07_AX_LIGHT_TEST := PersonalUITests/NoteParseUITests/testAX_LargeTextLightModeNoteParseUsable
IOS_PA07_AX_DARK_TEST := PersonalUITests/NoteParseUITests/testAX_LargeTextDarkModeNoteParseUsable
IOS_PA08_AX_LIGHT_TEST := PersonalUITests/MatterUITests/testAX_LargeTextLightModeMatterUsable
IOS_PA08_AX_DARK_TEST := PersonalUITests/MatterUITests/testAX_LargeTextDarkModeMatterUsable
IOS_PA09_AX_LIGHT_TEST := PersonalUITests/TodayUITests/testAX_LargeTextLightModeTodayUsable
IOS_PA09_AX_DARK_TEST := PersonalUITests/TodayUITests/testAX_LargeTextDarkModeTodayUsable
IOS_PA10_AX_LIGHT_TEST := PersonalUITests/SpendUITests/testAX_LargeTextLightModeSpendUsable
IOS_PA10_AX_DARK_TEST := PersonalUITests/SpendUITests/testAX_LargeTextDarkModeSpendUsable
IOS_PA13_AX_LIGHT_TEST := PersonalUITests/ScreenshotUITests/testAX_LargeTextLightModeScreenshotUsable
IOS_PA13_AX_DARK_TEST := PersonalUITests/ScreenshotUITests/testAX_LargeTextDarkModeScreenshotUsable
IOS_PA14_AX_LIGHT_TEST := PersonalUITests/PlacesUITests/testAX_LargeTextLightModePlacesUsable
IOS_PA14_AX_DARK_TEST := PersonalUITests/PlacesUITests/testAX_LargeTextDarkModePlacesUsable
IOS_PA21_AX_LIGHT_TEST := PersonalUITests/PrivacyUITests/testAX_LargeTextLightModePrivacyUsable
IOS_PA21_AX_DARK_TEST := PersonalUITests/PrivacyUITests/testAX_LargeTextDarkModePrivacyUsable
IOS_PA30_AX_LIGHT_TEST := PersonalUITests/PhotoCalendarUITests/testAX_LargeTextLightModePhotoCalendarUsable
IOS_PA30_AX_DARK_TEST := PersonalUITests/PhotoCalendarUITests/testAX_LargeTextDarkModePhotoCalendarUsable
IOS_PA31_AX_LIGHT_TEST := PersonalUITests/StageReviewUITests/testAX_LargeTextLightModeStageReviewUsable
IOS_PA31_AX_DARK_TEST := PersonalUITests/StageReviewUITests/testAX_LargeTextDarkModeStageReviewUsable
IOS_PA17_AX_LIGHT_TEST := PersonalUITests/ExperimentUITests/testAX_LargeTextLightModeExperimentUsable
IOS_PA17_AX_DARK_TEST := PersonalUITests/ExperimentUITests/testAX_LargeTextDarkModeExperimentUsable
IOS_PA18_AX_LIGHT_TEST := PersonalUITests/DeviceRepairUITests/testAX_LargeTextLightModeDevicesUsable
IOS_PA18_AX_DARK_TEST := PersonalUITests/DeviceRepairUITests/testAX_LargeTextDarkModeDevicesUsable
IOS_PA15_AX_LIGHT_TEST := PersonalUITests/SpendAskUITests/testAX_LargeTextLightModeSpendAskUsable
IOS_PA15_AX_DARK_TEST := PersonalUITests/SpendAskUITests/testAX_LargeTextDarkModeSpendAskUsable
IOS_PA20_AX_LIGHT_TEST := PersonalUITests/PreferenceMemoryUITests/testAX_LargeTextLightModePreferenceMemoryUsable
IOS_PA20_AX_DARK_TEST := PersonalUITests/PreferenceMemoryUITests/testAX_LargeTextDarkModePreferenceMemoryUsable
IOS_PA22_AX_LIGHT_TEST := PersonalUITests/ResearchBriefsUITests/testAX_LargeTextLightModeResearchBriefsUsable
IOS_PA22_AX_DARK_TEST := PersonalUITests/ResearchBriefsUITests/testAX_LargeTextDarkModeResearchBriefsUsable
IOS_PA25_AX_LIGHT_TEST := PersonalUITests/WatchIntakeUITests/testAX_LargeTextLightModeWatchIntakeUsable
IOS_PA25_AX_DARK_TEST := PersonalUITests/WatchIntakeUITests/testAX_LargeTextDarkModeWatchIntakeUsable
IOS_PA24_AX_LIGHT_TEST := PersonalUITests/PairedExchangeUITests/testAX_LargeTextLightModePairedExchangeUsable
IOS_PA24_AX_DARK_TEST := PersonalUITests/PairedExchangeUITests/testAX_LargeTextDarkModePairedExchangeUsable
WATCH_SCHEME := PersonalWatch
WATCH_SIM_NAME ?= Personal-PA25-Watch
WATCH_SIM_DEVICE_TYPE ?= com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-42mm
WATCH_SIM_RUNTIME ?= com.apple.CoreSimulator.SimRuntime.watchOS-26-5
# Optional override for the AC4 Mac-generated package demo; verify-ios leaves this empty and
# uses the committed shared fixtures in ios/TestFixtures (no installed Spaces binary needed).
PA03_PACKAGE_DIR ?=
# Optional output directory for PA-04 demo screenshots; empty during verify-ios.
PA04_EVIDENCE_DIR ?=
# Optional output directory for PA-05 demo screenshots; empty during verify-ios.
PA05_EVIDENCE_DIR ?=
# Optional output directory for PA-29 accessibility/dark-mode screenshots; empty during verify-ios.
PA29_AX_EVIDENCE_DIR ?=
# Optional output directory for PA-06 accessibility/light-dark screenshots and AC4 demo screenshots.
PA06_EVIDENCE_DIR ?=
# Optional output directory for PA-07 demo & accessibility screenshots.
PA07_EVIDENCE_DIR ?=
# Optional output directory for PA-08 demo & accessibility screenshots.
PA08_EVIDENCE_DIR ?=
# Optional output directory for PA-09 demo & accessibility screenshots.
PA09_EVIDENCE_DIR ?=
# Optional output directory for PA-10 demo & accessibility screenshots.
PA10_EVIDENCE_DIR ?=
# Optional output directory for PA-13 demo & accessibility screenshots.
PA13_EVIDENCE_DIR ?=
# Optional output directory for PA-14 demo & accessibility screenshots.
PA14_EVIDENCE_DIR ?=
# Optional output directory for PA-21 demo & accessibility screenshots.
PA21_EVIDENCE_DIR ?=
# Optional output directory for PA-30 demo & accessibility screenshots.
PA30_EVIDENCE_DIR ?=
# Optional output directory for PA-31 demo & accessibility screenshots.
PA31_EVIDENCE_DIR ?=
# Optional output directory for PA-17 demo & accessibility screenshots.
PA17_EVIDENCE_DIR ?=
# Optional output directory for PA-18 demo & accessibility screenshots.
PA18_EVIDENCE_DIR ?=
# Optional output directory for PA-15 demo & accessibility screenshots.
PA15_EVIDENCE_DIR ?=
# Optional output directory for PA-20 demo & accessibility screenshots.
PA20_EVIDENCE_DIR ?=
# Optional output directory for PA-22 demo & accessibility screenshots.
PA22_EVIDENCE_DIR ?=
# Optional output directory for PA-25 watch intake demo & accessibility screenshots.
PA25_EVIDENCE_DIR ?=
# Optional output directory for PA-24 paired exchange demo & accessibility screenshots.
PA24_EVIDENCE_DIR ?=
# Test-runner environment shared by the UI and accessibility stages below.
IOS_TEST_RUNNER_ENV := TEST_RUNNER_PA03_PACKAGE_DIR="$(PA03_PACKAGE_DIR)" TEST_RUNNER_PA04_EVIDENCE_DIR="$(PA04_EVIDENCE_DIR)" TEST_RUNNER_PA05_EVIDENCE_DIR="$(PA05_EVIDENCE_DIR)" TEST_RUNNER_PA29_EVIDENCE_DIR="$(PA29_AX_EVIDENCE_DIR)" TEST_RUNNER_PA06_EVIDENCE_DIR="$(PA06_EVIDENCE_DIR)" TEST_RUNNER_PA07_EVIDENCE_DIR="$(PA07_EVIDENCE_DIR)" TEST_RUNNER_PA08_EVIDENCE_DIR="$(PA08_EVIDENCE_DIR)" TEST_RUNNER_PA09_EVIDENCE_DIR="$(PA09_EVIDENCE_DIR)" TEST_RUNNER_PA10_EVIDENCE_DIR="$(PA10_EVIDENCE_DIR)" TEST_RUNNER_PA13_EVIDENCE_DIR="$(PA13_EVIDENCE_DIR)" TEST_RUNNER_PA14_EVIDENCE_DIR="$(PA14_EVIDENCE_DIR)" TEST_RUNNER_PA21_EVIDENCE_DIR="$(PA21_EVIDENCE_DIR)" TEST_RUNNER_PA30_EVIDENCE_DIR="$(PA30_EVIDENCE_DIR)" TEST_RUNNER_PA31_EVIDENCE_DIR="$(PA31_EVIDENCE_DIR)" TEST_RUNNER_PA17_EVIDENCE_DIR="$(PA17_EVIDENCE_DIR)" TEST_RUNNER_PA18_EVIDENCE_DIR="$(PA18_EVIDENCE_DIR)" TEST_RUNNER_PA15_EVIDENCE_DIR="$(PA15_EVIDENCE_DIR)" TEST_RUNNER_PA20_EVIDENCE_DIR="$(PA20_EVIDENCE_DIR)" TEST_RUNNER_PA22_EVIDENCE_DIR="$(PA22_EVIDENCE_DIR)" TEST_RUNNER_PA25_EVIDENCE_DIR="$(PA25_EVIDENCE_DIR)" TEST_RUNNER_PA24_EVIDENCE_DIR="$(PA24_EVIDENCE_DIR)"

define FIND_SIM_UDID
xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(IOS_SIM_NAME)'), ''))"
endef

define REQUIRE_SIM_UDID
UDID=$$($(FIND_SIM_UDID)); \
if [ -z "$$UDID" ]; then \
	echo "Error: isolated simulator '$(IOS_SIM_NAME)' not found" >&2; \
	exit 1; \
fi
endef

.PHONY: ios-ensure-sim ios-generate ios-build ios-test-unit ios-test-ui ios-perf-release verify-ios ios-demo watch-ensure-sim watch-build watch-test-unit watch-perf-release

ios-ensure-sim:
	@UDID=$$($(FIND_SIM_UDID)); \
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
	@$(REQUIRE_SIM_UDID); \
	xcodebuild build \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		CODE_SIGN_IDENTITY=-

ios-test-unit: ios-generate ios-ensure-sim
	@$(REQUIRE_SIM_UDID); \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		-only-testing:PersonalTests \
		CODE_SIGN_IDENTITY=-

# Self-contained: UI tests use committed fixtures from ios/TestFixtures unless
# PA03_PACKAGE_DIR is explicitly supplied (AC4 demo with fresh Mac-generated packages).
ios-test-ui: ios-generate ios-ensure-sim
	@$(REQUIRE_SIM_UDID); \
	xcrun simctl ui "$$UDID" content_size large; \
	$(IOS_TEST_RUNNER_ENV) xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		-only-testing:PersonalUITests \
		-skip-testing:$(IOS_AX5_TEST) \
		-skip-testing:$(IOS_PA04_AX_TEST) \
		-skip-testing:$(IOS_PA29_AX_TEST) \
		-skip-testing:$(IOS_PA06_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA06_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA07_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA07_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA08_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA08_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA09_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA09_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA10_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA10_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA13_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA13_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA14_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA14_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA21_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA21_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA30_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA30_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA31_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA31_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA17_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA17_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA18_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA18_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA15_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA15_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA20_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA20_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA22_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA22_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA25_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA25_AX_DARK_TEST) \
		-skip-testing:$(IOS_PA24_AX_LIGHT_TEST) \
		-skip-testing:$(IOS_PA24_AX_DARK_TEST) \
		CODE_SIGN_IDENTITY=- && \
	(xcrun simctl ui "$$UDID" content_size accessibility-extra-extra-large; \
	xcrun simctl ui "$$UDID" appearance light; \
	$(IOS_TEST_RUNNER_ENV) xcodebuild test-without-building \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)" \
		-only-testing:$(IOS_AX5_TEST) \
		-only-testing:$(IOS_PA04_AX_TEST) \
		-only-testing:$(IOS_PA06_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA07_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA08_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA09_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA10_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA13_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA14_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA21_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA30_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA31_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA17_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA18_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA15_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA20_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA22_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA25_AX_LIGHT_TEST) \
		-only-testing:$(IOS_PA24_AX_LIGHT_TEST) \
		CODE_SIGN_IDENTITY=-; \
	RC=$$?; \
	if [ $$RC -eq 0 ]; then \
		xcrun simctl ui "$$UDID" appearance dark; \
		$(IOS_TEST_RUNNER_ENV) xcodebuild test-without-building \
			-project $(IOS_PROJECT) \
			-scheme $(IOS_SCHEME) \
			-configuration Debug \
			-destination "platform=iOS Simulator,id=$$UDID" \
			-derivedDataPath "$(IOS_DERIVED_DATA)" \
			-only-testing:$(IOS_PA29_AX_TEST) \
			-only-testing:$(IOS_PA06_AX_DARK_TEST) \
			-only-testing:$(IOS_PA07_AX_DARK_TEST) \
			-only-testing:$(IOS_PA08_AX_DARK_TEST) \
			-only-testing:$(IOS_PA09_AX_DARK_TEST) \
			-only-testing:$(IOS_PA10_AX_DARK_TEST) \
			-only-testing:$(IOS_PA13_AX_DARK_TEST) \
			-only-testing:$(IOS_PA14_AX_DARK_TEST) \
			-only-testing:$(IOS_PA21_AX_DARK_TEST) \
			-only-testing:$(IOS_PA30_AX_DARK_TEST) \
			-only-testing:$(IOS_PA31_AX_DARK_TEST) \
			-only-testing:$(IOS_PA17_AX_DARK_TEST) \
			-only-testing:$(IOS_PA18_AX_DARK_TEST) \
			-only-testing:$(IOS_PA15_AX_DARK_TEST) \
			-only-testing:$(IOS_PA20_AX_DARK_TEST) \
			-only-testing:$(IOS_PA22_AX_DARK_TEST) \
			-only-testing:$(IOS_PA25_AX_DARK_TEST) \
			-only-testing:$(IOS_PA24_AX_DARK_TEST) \
			CODE_SIGN_IDENTITY=-; \
		RC=$$?; \
	fi; \
	xcrun simctl ui "$$UDID" appearance light; \
	xcrun simctl ui "$$UDID" content_size large; \
	exit $$RC)

ios-perf-release: ios-generate ios-ensure-sim
	@$(REQUIRE_SIM_UDID); \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(IOS_SCHEME) \
		-configuration Release \
		-destination "platform=iOS Simulator,id=$$UDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)-release" \
		-only-testing:PersonalPerfTests \
		CODE_SIGN_IDENTITY=-

verify-ios: ios-test-unit watch-test-unit ios-test-ui ios-perf-release

ios-demo: ios-build
	@$(REQUIRE_SIM_UDID); \
	APP_PATH="$(IOS_DERIVED_DATA)/Build/Products/Debug-iphonesimulator/Personal.app"; \
	if [ -d "$(IOS_DEVICEHUB_APP)" ] && open "$(IOS_DEVICEHUB_APP)" --args -CurrentDeviceUDID "$$UDID" 2>/dev/null; then \
		echo "已在 DeviceHub 打开模拟器窗口 ($$UDID)"; \
	else \
		echo "提示：未找到 DeviceHub（$(IOS_DEVICEHUB_APP)），已跳过打开模拟器窗口；请在 Xcode 的 Window > Devices and Simulators 中查看设备 $$UDID"; \
	fi; \
	xcrun simctl install "$$UDID" "$$APP_PATH"; \
	xcrun simctl terminate "$$UDID" "$(IOS_BUNDLE_ID)" 2>/dev/null || true; \
	xcrun simctl launch "$$UDID" "$(IOS_BUNDLE_ID)"

define FIND_WATCH_SIM_UDID
xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$(WATCH_SIM_NAME)'), ''))"
endef

watch-ensure-sim:
	@WUDID=$$($(FIND_WATCH_SIM_UDID)); \
	if [ -z "$$WUDID" ]; then \
		WUDID=$$(xcrun simctl create "$(WATCH_SIM_NAME)" "$(WATCH_SIM_DEVICE_TYPE)" "$(WATCH_SIM_RUNTIME)"); \
		echo "Created isolated Watch simulator $(WATCH_SIM_NAME) ($$WUDID)"; \
	else \
		echo "Using isolated Watch simulator $(WATCH_SIM_NAME) ($$WUDID)"; \
	fi; \
	xcrun simctl boot "$$WUDID" 2>/dev/null || true; \
	xcrun simctl bootstatus "$$WUDID" -b

watch-build: ios-generate watch-ensure-sim
	@WUDID=$$($(FIND_WATCH_SIM_UDID)); \
	xcodebuild build \
		-project $(IOS_PROJECT) \
		-scheme $(WATCH_SCHEME) \
		-configuration Debug \
		-destination "platform=watchOS Simulator,id=$$WUDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)-watch" \
		CODE_SIGN_IDENTITY=-

watch-test-unit: ios-generate watch-ensure-sim
	@WUDID=$$($(FIND_WATCH_SIM_UDID)); \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(WATCH_SCHEME) \
		-configuration Debug \
		-destination "platform=watchOS Simulator,id=$$WUDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)-watch" \
		-only-testing:PersonalWatchTests \
		CODE_SIGN_IDENTITY=-

watch-perf-release: ios-generate watch-ensure-sim
	@WUDID=$$($(FIND_WATCH_SIM_UDID)); \
	xcodebuild test \
		-project $(IOS_PROJECT) \
		-scheme $(WATCH_SCHEME) \
		-configuration Release \
		-destination "platform=watchOS Simulator,id=$$WUDID" \
		-derivedDataPath "$(IOS_DERIVED_DATA)-watch-release" \
		-only-testing:PersonalWatchTests/PersonalWatchTests/testAC5_WatchOSSimulatorReleaseLocalConfirmationP95Under300ms \
		CODE_SIGN_IDENTITY=-
