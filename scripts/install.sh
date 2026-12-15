#!/bin/sh
# Installs (or updates) transcendence from this folder. Copies one file; never edits your shell files or any agent's settings.
#   ./install.sh              install into $TRANSCENDENCE_HOME/bin (default ~/.transcendence/bin)
# Updating is running this again from a newer download: the old binary is kept as transcendence.previous. Nothing is
# checked online, ever. Your data in $TRANSCENDENCE_HOME is not touched; its databases upgrade themselves when opened.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
home=${TRANSCENDENCE_HOME:-$HOME/.transcendence}
bin=$home/bin

[ -x "$here/transcendence" ] || { echo "transcendence: no 'transcendence' program next to this script" >&2; exit 1; }
if [ -f "$here/transcendence.sha256" ]; then
  want=$(cut -d' ' -f1 "$here/transcendence.sha256")
  got=$(shasum -a 256 "$here/transcendence" | cut -d' ' -f1)
  [ "$want" = "$got" ] || { echo "transcendence: the program does not match its checksum; download it again" >&2; exit 1; }
fi
"$here/transcendence" about >/dev/null || { echo "transcendence: this program does not run on this machine" >&2; exit 1; }

mkdir -p "$bin"
if [ -x "$bin/transcendence" ]; then
  echo "replacing: $("$bin/transcendence" about 2>/dev/null || echo 'an older transcendence')"
  cp -f "$bin/transcendence" "$bin/transcendence.previous"
fi
cp -f "$here/transcendence" "$bin/transcendence.new"
chmod 755 "$bin/transcendence.new"
mv -f "$bin/transcendence.new" "$bin/transcendence"
if [ -d "$here/examples" ]; then mkdir -p "$home/examples" && cp -Rf "$here"/examples/* "$home/examples/"; fi
if [ -d "$here/docs" ]; then mkdir -p "$home/docs" && cp -f "$here"/docs/* "$home/docs/"; fi
echo "installed: $("$bin/transcendence" about)"
echo "location:  $bin/transcendence"
case ":$PATH:" in *":$bin:"*) ;; *) echo "note: $bin is not on your PATH. Add it, or run the full path." ;; esac
cat <<NEXT

next, when you want it:
  transcendence --root <project> analyze          index a project
  transcendence connect claude-code               show what connecting would change (nothing is written without --apply)
  transcendence serve                             then open the address printed by: transcendence url
  to go back: transcendence.previous is the version you replaced; uninstall.sh removes everything it installed
NEXT
