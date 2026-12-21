#!/usr/bin/env bash
set -euo pipefail

core=$1
config=$2
rev=$3
emacs=$4
sync_key="$rev:$emacs:$5"
env_key=$6
stamp="$core/.local/hm-doom-sync"

# Home Manager may already have linked .local/cache/tree-sitter. Never
# initialize Git over an existing non-Doom configuration.
if [[ ! -e "$core/.git" ]]; then
    if [[ -d "$core" && -n $(find "$core" -mindepth 1 -maxdepth 1 ! -name .local -print -quit) ]]; then
        echo "Refusing to replace non-Git Emacs configuration: $core" >&2
        exit 1
    fi
    git init -q "$core"
    git -C "$core" remote add origin https://github.com/doomemacs/core
fi

cd "$core"
current=$(git rev-parse --verify --quiet HEAD || true)
if [[ -n "$current" ]]; then
    if [[ ! -f bin/doom ]]; then
        echo "Not a Doom checkout: $core" >&2
        exit 1
    fi
    if ! git diff --quiet --ignore-submodules=all HEAD; then
        echo "Commit or stash local Doom changes before activating: $core" >&2
        exit 1
    fi
fi

# The flake supplies the exact Git revision. Keep a real, writable checkout
# for Doom's version checks, preserving .local and any local branches.
changed=false
if [[ "$current" != "$rev" ]]; then
    if ! git cat-file -e "$rev^{commit}" 2>/dev/null; then
        git fetch --no-tags --depth 1 https://github.com/doomemacs/core "$rev"
    fi
    git checkout --quiet --detach --no-overwrite-ignore "$rev"
    changed=true
fi

modules=$(git submodule status --recursive)
if [[ "$changed" == true || "$modules" =~ (^|$'\n')[+-] ]]; then
    git submodule sync --recursive
    git submodule update --init --recursive --checkout --depth 1
    changed=true
fi

previous=''
if [[ -f "$stamp" ]]; then
    previous=$(<"$stamp")
fi
if [[ "$changed" == true || "${previous%:*}" != "$sync_key" ||
      ! -f "$config/init.el" || ! -f "$config/packages.el" || ! -f "$config/config.el" ]]; then
    rm -f "$stamp"
    # Don't follow the managed config.org symlink back into the Nix store.
    "$emacs" --batch -Q --eval "(require 'ob-tangle)" \
        --eval "(setq vc-handled-backends nil
                      IS-LINUX (eq system-type 'gnu/linux)
                      IS-MAC (eq system-type 'darwin)
                      IS-WINDOWS (eq system-type 'windows-nt))" \
        "$config/config.org" --funcall org-babel-tangle
    # The checkout and tangled config already exist, so no install wizard.
    bin/doom sync --env
elif [[ "$previous" != "$sync_key:$env_key" ]]; then
    # Refresh the GUI environment without installing or updating packages.
    bin/doom sync --env --reload
else
    exit 0
fi

# A failed tangle or sync must be retried on the next activation.
mkdir -p "$core/.local"
printf '%s:%s\n' "$sync_key" "$env_key" > "$stamp"
