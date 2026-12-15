#!/bin/sh
# Builds the program-only download and exercises install, update, tamper check, uninstall and purge in a throwaway home.
# Never touches your real home or agent settings. Run after changing anything in scripts/.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
DIST=$tmp/dist "$repo/scripts/package.sh" --no-web >/dev/null 2>&1 || fail "package.sh"
pkg=$(echo "$tmp"/dist/transcendence-*/)
[ -f "$tmp"/dist/transcendence-*.tar.gz.sha256 ] || fail "no archive checksum"
( cd "$tmp/dist" && shasum -a 256 -c transcendence-*.tar.gz.sha256 >/dev/null ) || fail "archive checksum"
tar -tzf "$tmp"/dist/transcendence-*.tar.gz | grep -q "/LICENSE$" || fail "licence missing from the archive"
tar -tzf "$tmp"/dist/transcendence-*.tar.gz | grep -q "/examples/budget.toml$" || fail "examples missing"
tar -tzf "$tmp"/dist/transcendence-*.tar.gz | grep -q "/examples/plugins/stale-backups/plugin.toml$" || fail "example plugins missing"
tar -tzf "$tmp"/dist/transcendence-*.tar.gz | grep -q "/docs/PLUGIN_SDK.md$" || fail "SDK document missing"

export HOME=$tmp/h; mkdir -p "$HOME/.claude"; echo '{"theme":"dark"}' > "$HOME/.claude/settings.json"
cd "$pkg"
./install.sh >/dev/null || fail "install"
[ -f "$HOME/.transcendence/examples/plugins/language-mix/panel.sh" ] && [ -f "$HOME/.transcendence/docs/PLUGIN_SDK.md" ] || fail "install did not copy the examples and docs"
bin=$HOME/.transcendence/bin/transcendence
[ -x "$bin" ] || fail "binary not installed"
[ "$(cat "$HOME/.claude/settings.json")" = '{"theme":"dark"}' ] || fail "install touched the agent settings"
[ ! -e "$HOME/.zshrc" ] && [ ! -e "$HOME/.bashrc" ] && [ ! -e "$HOME/.profile" ] || fail "install touched a shell file"
./install.sh >/dev/null || fail "update"
[ -x "$HOME/.transcendence/bin/transcendence.previous" ] || fail "update did not keep the previous program"

cp -R "$pkg" "$tmp/tampered"; echo x >> "$tmp/tampered/transcendence"
( cd "$tmp/tampered" && ./install.sh >/dev/null 2>&1 ) && fail "a tampered program was installed"

"$bin" connect claude-code --apply >/dev/null || fail "connect"
./uninstall.sh >/dev/null 2>&1 && fail "uninstall ran while an agent was connected"
[ -x "$bin" ] || fail "uninstall removed the program despite refusing"
"$bin" disconnect claude-code --apply >/dev/null || fail "disconnect"
./uninstall.sh >/dev/null || fail "uninstall"
[ ! -e "$bin" ] || fail "program still there"
[ -d "$HOME/.transcendence" ] || fail "uninstall deleted the data"
./uninstall.sh --purge >/dev/null 2>&1 && fail "purge ran without --yes"
./install.sh >/dev/null && ./uninstall.sh --purge --yes >/dev/null || fail "purge"
[ ! -e "$HOME/.transcendence" ] || fail "purge left the data"
[ -f "$HOME/.claude/settings.json" ] || fail "purge removed the agent's settings"
echo "packaging: all checks passed"
