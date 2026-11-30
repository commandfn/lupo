#!/bin/sh
# Release notes for one version, e.g. `sh packaging/notes.sh 0.1.1`: that version's
# CHANGELOG.md lines as a diff block (+ green, ! orange, - red), then a signature.
set -e
v="$1"
lines=$(awk -v v="## $v" '$0 == v {on = 1; next} /^## / {on = 0} on && NF' "$(dirname "$0")/../CHANGELOG.md")
[ -n "$lines" ] || { echo "CHANGELOG.md has no section for $v" >&2; exit 1; }
echo '```diff'
printf '%s\n' "$lines" | sed -e 's/^\[+\]/+ [+]/' -e 's/^\[\\~\]/! [~]/' -e 's/^\[-\]/- [-]/'
printf '%s\n' '- [-] Removed Herobrine' '```' '' '*from marcus with ❤️*'
