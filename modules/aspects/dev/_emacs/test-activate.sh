#!/usr/bin/env bash
set -euo pipefail

script=$1
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME=$root GIT_CONFIG_GLOBAL=$root/.gitconfig GIT_CONFIG_NOSYSTEM=1
core=$root/emacs
config=$root/doom
mkdir -p "$core/.local/cache" "$config" "$root/upstream/bin"
touch "$core/.local/cache/keep" "$config/config.org"

# Stand in for both upstream repositories. No network or real user profile.
git config --global user.name test
git config --global user.email test@example.org
git config --global protocol.file.allow always
git config --global "url.file://$root/upstream.insteadOf" https://github.com/doomemacs/core
git init -q "$root/modules"
git -C "$root/modules" commit -qm modules --allow-empty
git init -q "$root/upstream"
git -C "$root/upstream" submodule add -q "file://$root/modules" sources/doom+
printf '#!%s\n' "$BASH" > "$root/upstream/bin/doom"
cat >> "$root/upstream/bin/doom" <<'SH'
echo "$*" >> "$HOME/log"
test ! -f "$HOME/fail"
SH
printf '#!%s\ntouch "%s/"{config,init,packages}.el\n' "$BASH" "$config" > "$root/tangle"
chmod +x "$root/upstream/bin/doom" "$root/tangle"
git -C "$root/upstream" add bin/doom
git -C "$root/upstream" commit -qm first
first=$(git -C "$root/upstream" rev-parse HEAD)
git -C "$root/upstream" commit -qm second --allow-empty
second=$(git -C "$root/upstream" rev-parse HEAD)

activate() {
    bash "$script" "$core" "$config" "$1" "$root/tangle" "$2" "$3"
}

# Bootstrap at the pin, not the current upstream branch tip.
activate "$first" config env
test "$(git -C "$core" rev-parse HEAD)" = "$first"
test -f "$core/sources/doom+/.git"
test -f "$core/.local/cache/keep"
activate "$first" config env
activate "$first" config tools
test "$(<"$root/log")" = $'sync --env\nsync --env --reload'

touch "$root/fail"
if activate "$first" edited tools; then exit 1; fi
rm "$root/fail"
activate "$first" edited tools
test "$(wc -l < "$root/log")" -eq 4

echo '# local edit' >> "$core/bin/doom"
if activate "$second" edited tools; then exit 1; fi
grep -q 'local edit' "$core/bin/doom"
git -C "$core" restore bin/doom
activate "$second" edited tools
test "$(git -C "$core" rev-parse HEAD)" = "$second"
activate "$first" edited tools
test "$(git -C "$core" rev-parse HEAD)" = "$first"
test "$(grep -cx 'sync --env' "$root/log")" -eq 5
