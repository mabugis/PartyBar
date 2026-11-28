#!/bin/bash
# Downloads every party parrot GIF from cultofthepartyparrot.com into Party Bar's GIF folder.
#   ./fetch-parrots.sh           add the parrots you don't have yet
#   ./fetch-parrots.sh --force   download all of them again
set -euo pipefail

SITE="https://cultofthepartyparrot.com"
DEST="$HOME/Library/Application Support/PartyBar/Parrots"
FORCE="${1:-}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Reading the parrot list from $SITE ..."
curl -fsSL --max-time 30 -A "PartyBar/1.0" -o "$WORK/index.html" "$SITE/"

# Every GIF under /parrots/ and /other-parrots/ (not guests or flags), HD copy preferred.
grep -o -E '"/(parrots|other-parrots)/[^"]+\.gif"' "$WORK/index.html" | tr -d '"' | sort -u > "$WORK/all.txt"
# Plus the Bosnian flag parrot, which Party Bar keeps pinned on the left of the parade.
echo "/flags/hd/bosniaandherzegovinaparrot.gif" >> "$WORK/all.txt"
{ grep '/hd/' "$WORK/all.txt" || true; grep -v '/hd/' "$WORK/all.txt" || true; } \
  | grep -E '/[A-Za-z0-9_.-]+\.gif$' \
  | awk -F/ '!seen[$NF]++' > "$WORK/pick.txt"

mkdir -p "$DEST" "$WORK/gifs"
: > "$WORK/todo.txt"
while read -r path; do
  name="${path##*/}"
  if [[ "$FORCE" == "--force" || ! -f "$DEST/$name" ]]; then echo "$path" >> "$WORK/todo.txt"; fi
done < "$WORK/pick.txt"

TOTAL=$(wc -l < "$WORK/pick.txt" | tr -d ' ')
TODO=$(wc -l < "$WORK/todo.txt" | tr -d ' ')
echo "The site has $TOTAL parrots; downloading $TODO..."

export SITE WORK
xargs -P 4 -I{} sh -c 'curl -fsSL --max-time 30 -A "PartyBar/1.0" -o "$WORK/gifs/$(basename "$1")" "$SITE$1" || echo "  failed: $1" >&2' _ {} < "$WORK/todo.txt"

added=0
skipped=0
for f in "$WORK"/gifs/*.gif; do
  [ -e "$f" ] || continue
  if [ "$(head -c 4 "$f")" = "GIF8" ]; then
    cp "$f" "$DEST/"
    added=$((added + 1))
  else
    echo "  not a GIF, skipped: ${f##*/}"
    skipped=$((skipped + 1))
  fi
done

echo "Added $added parrots. You now have $(ls "$DEST" | wc -l | tr -d ' ') in $DEST"
if [ "$skipped" -gt 0 ]; then echo "$skipped downloads were skipped."; fi

# Tell a running Party Bar to pick them up.
if pgrep -x PartyBar >/dev/null; then open "partybar://reload"; fi
