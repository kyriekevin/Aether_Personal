.PHONY: bridge-build-release bridge-test bridge-demo bridge-bench bridge-writeback-demo bridge-writeback-bench verify-bridge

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

bridge-writeback-demo: bridge-build-release
	python3 -B $(BRIDGE_DIR)/scripts/demo_writeback.py --bridge-bin $(BRIDGE_RELEASE_BIN)

bridge-writeback-bench: bridge-build-release
	python3 -B $(BRIDGE_DIR)/scripts/bench_writeback.py --bridge-bin $(BRIDGE_RELEASE_BIN)

verify-bridge: bridge-test bridge-demo bridge-bench bridge-writeback-demo bridge-writeback-bench
	@echo "PASS verify-bridge (tests + isolated real-package read replay + Release P95 benchmark + PA-27 isolated writeback replay + single-preview P95 benchmark)"
