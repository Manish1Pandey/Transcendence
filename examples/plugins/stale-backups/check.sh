#!/bin/sh
# Prints {"violations":[...]} for every *.bak or *~ file under the project root.
cat >/dev/null
cd "$TRANSCENDENCE_ROOT" || exit 1
first=1
printf '{"violations":['
find . \( -name '*.bak' -o -name '*~' \) -not -path './.git/*' -not -path './.transcendence/*' | sed 's|^\./||' | while IFS= read -r f; do
  [ "$first" = 1 ] || printf ','
  first=0
  esc=$(printf '%s' "$f" | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf '{"file":"%s","detail":"backup file"}' "$esc"
done
printf ']}'
