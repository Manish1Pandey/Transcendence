#!/bin/sh
# Builds a download for this machine: dist/transcendence-<version>-<os>-<arch>.tar.gz (+ .sha256).
#   scripts/package.sh              with the web dashboard inside the program (needs Flutter)
#   scripts/package.sh --no-web     program only; `serve` then says it has no web dashboard
#   scripts/package.sh --with-app   also build the macOS desktop app and zip it next to the download
# Output goes to $DIST (default <repo>/dist). The result is checked by running it before anything is written.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
dist=${DIST:-$repo/dist}
web=1; app=0
for a in "$@"; do
  case "$a" in --no-web) web=0 ;; --with-app) app=1 ;; *) echo "unknown option: $a" >&2; exit 2 ;; esac
done
core=$repo/crates/core
version=$(sed -n 's/^version = "\(.*\)"/\1/p' "$core/Cargo.toml" | head -1)
os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
name=transcendence-$version-$os-$arch

if [ "$web" = 1 ]; then
  echo "== web dashboard"
  (cd "$repo/dashboard" && flutter build web --release --no-web-resources-cdn)
  rm -rf "$core/web" && cp -R "$repo/dashboard/build/web" "$core/web"
  # Offline means offline: the page must not load anything from the internet.
  if grep -rlE 'gstatic\.com|fonts\.googleapis|cdn\.jsdelivr|unpkg\.com' "$core/web" >/dev/null 2>&1; then
    echo "the web build still points at an online address:" >&2
    grep -rlE 'gstatic\.com|fonts\.googleapis|cdn\.jsdelivr|unpkg\.com' "$core/web" >&2
    exit 1
  fi
else
  rm -rf "$core/web"
fi

echo "== program"
(cd "$core" && cargo build --release)
bin=$core/target/release/transcendence

echo "== check"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp/home; mkdir -p "$HOME"
"$bin" about
"$bin" --json about | grep -q "\"web_dashboard_included\": $( [ "$web" = 1 ] && echo true || echo false )" || { echo "the program disagrees with how it was asked to be built" >&2; exit 1; }
port=$((20000 + $$ % 20000))
mkdir -p "$tmp/proj" && printf 'def a():\n    return 1\n' > "$tmp/proj/a.py"
"$bin" --root "$tmp/proj" analyze >/dev/null
"$bin" --root "$tmp/proj" --events-db "$tmp/ev.db" serve --port "$port" >/dev/null 2>&1 &
srv=$!
trap 'kill $srv 2>/dev/null || true; rm -rf "$tmp"' EXIT
i=0; until curl -s -o /dev/null "http://127.0.0.1:$port/api/health" 2>/dev/null || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.2; done
tok=$(cat "$HOME/.transcendence/token")
[ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $tok" "http://127.0.0.1:$port/api/health")" = 200 ] || { echo "the API did not answer" >&2; exit 1; }
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/api/health")" = 401 ] || { echo "the API answered without a token" >&2; exit 1; }
page=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/")
if [ "$web" = 1 ]; then [ "$page" = 200 ] || { echo "the dashboard page did not load ($page)" >&2; exit 1; }
else [ "$page" = 404 ] || { echo "expected no dashboard page ($page)" >&2; exit 1; }; fi
kill $srv 2>/dev/null || true; wait $srv 2>/dev/null || true
echo "ok"

echo "== assemble"
out=$dist/$name
rm -rf "$out"; mkdir -p "$out/examples"
cp "$bin" "$out/transcendence"
( cd "$out" && shasum -a 256 transcendence > transcendence.sha256 )
cp "$repo/scripts/install.sh" "$repo/scripts/uninstall.sh" "$repo/LICENSE" "$repo/README.md" "$out/"
cp -R "$repo"/examples/* "$out/examples/"
mkdir -p "$out/docs" && cp "$repo"/docs/*.md "$out/docs/"
echo "$version" > "$out/VERSION"
( cd "$dist" && tar -czf "$name.tar.gz" "$name" && shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256" )
echo "built: $dist/$name.tar.gz"

if [ "$app" = 1 ]; then
  echo "== desktop app"
  (cd "$repo/dashboard" && flutter build macos --release)
  ditto -c -k --keepParent "$repo/dashboard/build/macos/Build/Products/Release/transcendence_dashboard.app" "$dist/Transcendence-$version-macos.zip"
  echo "built: $dist/Transcendence-$version-macos.zip"
fi
