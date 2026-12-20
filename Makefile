# Shortcuts for common tasks. Run `make help` to list them.
.PHONY: help build test clean release

help: ## List available targets
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'

build: ## Build and sign gtok (prints the binary's path last)
	@scripts/build.sh

test: ## Run the interactive acceptance checks (YubiKey inserted)
	@tests/checks.sh

clean: ## Remove build products
	@rm -rf .build

release: ## Publish a release: make release VERSION=X.Y.Z
	@test -n "$(VERSION)" || (echo "usage: make release VERSION=X.Y.Z" && exit 1)
	@scripts/release.sh $(VERSION)
