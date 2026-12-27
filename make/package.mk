.PHONY: package-generate

PACKAGE_OUT ?= /private/tmp/personal-pa03-packages

package-generate: bridge-build-release
	python3 -B $(BRIDGE_DIR)/scripts/export_synthetic_package.py \
		--bridge-bin $(BRIDGE_RELEASE_BIN) \
		--out-dir "$(PACKAGE_OUT)"
