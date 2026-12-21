SHELL := /usr/bin/env bash

HOST ?= $(shell hostname -s)

.PHONY: help check test test-builder build lint flake mac-hostname mac-brew mac-nix mac-flake nixos-boot nixos-home
.DEFAULT_GOAL := help

define get_arg
    $(eval target := $(firstword $(MAKECMDGOALS)))
    $(eval arg := $(target)_arg)
    $(eval $(arg) := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS)))
    $(eval $($(arg))::;@:)
endef

help: ## Print this message
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "\033[36m%20s\033[0m : %s\n", $$1, $$2}' $(MAKEFILE_LIST)

check: ## Evaluate every host, home and flake output without building
	@nix flake check --all-systems --no-build

test: ## Build native flake checks and run their tests
	@nix flake check

test-builder: ## Exercise ARM and x86 Linux builds on the configured builders
	@nix build --impure --max-jobs 0 --no-link -L --file scripts/test-linux-builder.nix

build: ## Build the current system without switching (override HOST=name)
ifeq ($(shell uname -s),Darwin)
	@nix build '.#darwinConfigurations.$(HOST).system'
else
	@nix build '.#nixosConfigurations.$(HOST).config.system.build.toplevel' \
		'.#homeConfigurations."$(USER)@$(HOST)".activationPackage'
endif

lint: ## Check Nix formatting, unused declarations and shell scripts
	@nix build --no-link ".#checks.$$(nix eval --impure --raw --expr builtins.currentSystem).lint"

flake: ## Rebuild the flake inputs
	@nix run .#write-flake

mac-hostname: res := $(call get_arg)
mac-hostname: ## Set the macOS hostname (usage: `make mac-hostname <name>`)
	@sudo scutil --set HostName $($@_arg)
	@sudo scutil --set LocalHostName $($@_arg)
	@sudo scutil --set ComputerName $($@_arg)

mac-brew: ## Install Homebrew on macOS
	@curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh | bash -s
	@echo 'For this shell, run: eval "$$(/opt/homebrew/bin/brew shellenv)"'

mac-nix: ## Install Nix on macOS
	@curl -fsSL https://install.determinate.systems/nix | sh -s -- install --prefer-upstream-nix

mac-flake: ## Bootstrap nix-darwin on macOS
	@sudo nix run nix-darwin -- switch --flake .

nixos-boot: ## Add a new boot configuration on NixOS
	@nixos-rebuild --flake . boot

nixos-home: ## Bootstrap home-manager on NixOS
	@nix run home-manager/master -- --flake . switch

cmd-%: # Check that a command exists.
	@: $(if $$(command -v ${*} 2>/dev/null),,$(error Please install "${*}" first))
