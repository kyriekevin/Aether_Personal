.PHONY: bridge-build-release bridge-test bridge-demo bridge-bench verify-bridge

BRIDGE_DIR := bridge
BRIDGE_RELEASE_BIN := $(BRIDGE_DIR)/.build/release/pa-bridge

bridge-build-release:
	cd $(BRIDGE_DIR) && swift build -c release --product pa-bridge

bridge-test:
	cd $(BRIDGE_DIR) && swift build && swift test

bridge-demo: bridge-build-release
	python3 -B $(BRIDGE_DIR)/scripts/demo_replay.py --bridge-bin $(BRIDGE_RELEASE_BIN)

bridge-bench: bridge-build-release
	python3 -B $(BRIDGE_DIR)/scripts/bench_release.py --bridge-bin $(BRIDGE_RELEASE_BIN)

verify-bridge: bridge-test bridge-demo bridge-bench
	@echo "PASS verify-bridge (tests + isolated real-package replay + Release P95 benchmark)"
