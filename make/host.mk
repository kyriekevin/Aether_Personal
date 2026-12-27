.PHONY: host-bridge host-build host-extension host-test verify-host

HOST_DIR := host
HOST_RELEASE_BIN := $(HOST_DIR)/.build/release/personal-summary-extension
HOST_EXT_BIN := $(HOST_DIR)/extension/bin/personal-summary-darwin-arm64
HOST_BRIDGE_BIN := bridge/.build/release/pa-bridge

host-bridge:
	cd bridge && swift build -c release --product pa-bridge

host-build:
	cd $(HOST_DIR) && swift build -c release

host-extension: host-build
	mkdir -p $(HOST_DIR)/extension/bin
	cp $(HOST_RELEASE_BIN) $(HOST_EXT_BIN)
	chmod +x $(HOST_EXT_BIN)

host-test: host-bridge
	cd $(HOST_DIR) && swift build && swift test

verify-host: host-extension host-bridge host-test
	python3 -B $(HOST_DIR)/scripts/verify_isolated_host.py \
		--extension-dir $(HOST_DIR)/extension \
		--bridge-bin $(HOST_BRIDGE_BIN) \
		$(HOST_VERIFY_ARGS)
	@echo "PASS verify-host (isolated Persona host AC1-AC5, synthetic data, temporary HOME/Postgres/Chrome profile)"
