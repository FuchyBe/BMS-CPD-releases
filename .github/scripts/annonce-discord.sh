#!/bin/sh
# Posts the announcement of a new version in a Discord channel.
#   annonce-discord.sh <manifest now> [<manifest before>]
# The address of the channel (a Discord webhook) is read from $DISCORD_RELEASE_WEBHOOK: it is a secret of this
# repository, never written in a file. Without it, or when the version has not changed, nothing is posted.
# Text in English: the field "notes_en" of the manifest when the release gave one; no mention of anyone.
set -eu
NOW="$1"; BEFORE="${2:-}"
V=$(jq -r '.version // ""' "$NOW")
[ -n "$V" ] || { echo "no version in $NOW"; exit 0; }
if [ -n "$BEFORE" ] && [ -f "$BEFORE" ] && [ "$(jq -r '.version // ""' "$BEFORE" 2>/dev/null)" = "$V" ]; then
  echo "version unchanged ($V): nothing to announce"; exit 0
fi
[ -n "${DISCORD_RELEASE_WEBHOOK:-}" ] || { echo "no webhook set: nothing posted"; exit 0; }
BODY=$(jq -c '
  def cut(n): if length > n then .[0:n-1] + "…" else . end;
  ((.notes_en // "") | gsub("^\\s+|\\s+$"; "")) as $n
  | { username: "BMS Glass",
      allowed_mentions: { parse: [] },
      content: ( "**BMS Glass " + .version + "** is out.\n"
        + (if $n != "" then "\n" + ($n | cut(1200)) + "\n" else "" end)
        + "\nInstaller: <" + (.setup_url // .url) + ">"
        + "\nPortable exe: <" + .url + ">"
        + "\nManuals (EN / FR): <https://github.com/FuchyBe/BMS-CPD-releases/tree/main/manuel>"
        + "\nInstalled copies update by themselves." ) }' "$NOW")
# the address is given to curl through a file descriptor, so it never shows in the command line or the log
CODE=$(printf 'url = "%s"\n' "$DISCORD_RELEASE_WEBHOOK" | curl -sS -o /dev/null -w '%{http_code}' -K - \
  -H 'Content-Type: application/json' --data-binary "$BODY") || { echo "post failed"; exit 1; }
case "$CODE" in 2??) echo "announced $V";; *) echo "Discord answered $CODE"; exit 1;; esac
