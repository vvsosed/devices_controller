# Devices Controller — Yocto build helpers (Dockerized via kas-container).
#
# Requires: docker. kas-container is vendored in scripts/ and pinned to 5.5,
# whose Debian trixie container is a supported Wrynose build host.
KAS_FILE      ?= kas/devices-controller.yml
KAS_CONTAINER ?= ./scripts/kas-container

# Downloads and shared state live outside build/, so `make clean` keeps them.
# kas-container creates these directories and passes them into the container.
export DL_DIR     ?= $(CURDIR)/downloads
export SSTATE_DIR ?= $(CURDIR)/sstate-cache

.DEFAULT_GOAL := help

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

test: ## Run the host tests (shell tests, Python unit tests, layer lint)
	./scripts/run-tests.sh

# gen-dev-keys.sh does nothing when the keys already exist.
keys: ## Generate the development signing key (once)
	@if [ -e scripts/gen-dev-keys.sh ]; then ./scripts/gen-dev-keys.sh; \
	else echo "keys: scripts/gen-dev-keys.sh not present yet, nothing to do"; fi

build: keys test ## Build the image and the update file (full build; long)
	$(KAS_CONTAINER) build $(KAS_FILE)

shell: keys ## Drop into a kas build shell (bitbake available)
	$(KAS_CONTAINER) shell $(KAS_FILE)

dump: ## Fetch/parse layers and dump the resolved config (no build)
	$(KAS_CONTAINER) dump $(KAS_FILE)

clean: ## Remove the build directory (keeps downloads/ and sstate-cache/)
	rm -rf build

.PHONY: help test keys build shell dump clean
