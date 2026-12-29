#!/bin/bash
# Writes the text of a release: which versions can play together, then how to play.
# release_notes.sh v0.2.30 | release_notes.sh --protocol     Needs all tags (git fetch --tags).
set -euo pipefail
cd "$(dirname "$0")"
of() { grep -oP 'PROTOCOL := \K[0-9]+'; }
NOW=$(of < game/sim/defs.gd)
if [ "$1" = --protocol ]; then echo "$NOW"; exit; fi
echo "## Network version $NOW"
echo
echo "Everyone in a game needs the same **network version**. The menu shows yours at the top."
echo
echo "| Network version | Releases that can play together |"
echo "|---|---|"
{ git tag --list 'v*' --sort=version:refname | grep -vx "$1" | while read -r t; do echo "$t $(git show "$t:game/sim/defs.gd" | of)"; done; echo "$1 $NOW"; } |
	awk '{ if (!($2 in first)) { first[$2] = $1; order[++n] = $2 } last[$2] = $1 }
		END { for (i = n; i > 0; i--) { p = order[i]; print "| " p (i == n ? " (this release)" : "") " | " first[p] (first[p] == last[p] ? "" : " to " last[p]) " |" } }'
echo
echo "## How to play"
echo
echo '```text'
tr -d '\r' < HOW_TO_PLAY.txt
echo '```'
