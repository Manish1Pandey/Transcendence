#!/bin/sh
# Removes the transcendence program. Refuses while an agent is still connected to it, because that agent would then call a
# program that is gone. Your data is kept unless you say otherwise.
#   ./uninstall.sh                 remove the program
#   ./uninstall.sh --purge --yes   also delete $TRANSCENDENCE_HOME (events, token, settings, examples)
#   ./uninstall.sh --force         remove the program even if an agent is still connected
# Project folders keep their own .transcendence/ (index, rules, budgets): delete those by hand if you want them gone.
set -eu
home=${TRANSCENDENCE_HOME:-$HOME/.transcendence}
bin=$home/bin
purge=0; yes=0; force=0
for a in "$@"; do
  case "$a" in --purge) purge=1 ;; --yes) yes=1 ;; --force) force=1 ;; *) echo "unknown option: $a" >&2; exit 2 ;; esac
done
[ "$purge" = 0 ] || [ "$yes" = 1 ] || { echo "--purge deletes $home for good; add --yes to confirm" >&2; exit 2; }

if [ -x "$bin/transcendence" ] && [ "$force" = 0 ]; then
  connected=""
  for p in $("$bin/transcendence" profiles --json 2>/dev/null | grep -o '"profile": *"[^"]*"' | sed 's/.*: *"\(.*\)"/\1/'); do
    out=$("$bin/transcendence" disconnect "$p" 2>/dev/null || true)
    case "$out" in *"(none found)"*|"") ;; *) connected="$connected $p" ;; esac
  done
  if [ -n "$connected" ]; then
    echo "still connected to:$connected" >&2
    for p in $connected; do echo "  run first: $bin/transcendence disconnect $p --apply" >&2; done
    echo "then run this again (or use --force)" >&2
    exit 1
  fi
fi
rm -f "$bin/transcendence" "$bin/transcendence.previous" "$bin/transcendence.new"
rmdir "$bin" 2>/dev/null || true
if [ "$purge" = 1 ]; then rm -rf "$home"; echo "removed the program and $home"; else echo "removed the program; your data is still in $home"; fi
