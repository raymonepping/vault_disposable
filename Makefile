.DEFAULT_GOAL := help
SHELL := /bin/bash

.PHONY: help check up down status destroy reset seed verify lint show

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-9s %s\n", $$1, $$2}'

check: ## Podman, openssl, jq and curl are installed
	@for t in podman openssl jq curl; do command -v $$t >/dev/null || { echo "$$t is required" >&2; exit 1; }; done; echo "tools ok"

up: check ## Create or start the one-node Vault, unseal it, bootstrap on first run
	@scripts/vault.sh up

down: ## Stop Vault, keep its data
	@scripts/vault.sh down

status: ## Container state and sys/health code
	@scripts/vault.sh status

destroy: ## Remove the container, its volume, .secrets/ and .build/
	@scripts/vault.sh destroy

reset: destroy up ## destroy, then up: a fresh, empty Vault

seed: ## Add synthetic numbers (ARGS="--users 20 --apps 5 --tokens 3 --secrets 25")
	@scripts/seed.sh $(ARGS)

verify: lint ## shellcheck, then live checks against the running Vault
	@scripts/verify.sh

lint: ## shellcheck every script
	@shellcheck -x scripts/*.sh

show: ## Print the commands that point vault_toolbox at this Vault
	@scripts/show.sh
