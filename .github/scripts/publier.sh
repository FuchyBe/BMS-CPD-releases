#!/bin/sh
# Publishes a release of BMS Glass pushed on the branch "a-signer" (one commit ahead of main: the files under
# v<version>/ and the manifest, no signature). Run by the workflow "Signature" from a checkout of that branch.
#
# Since 23/12/2026 the programs are no longer kept in the repository (140 MB a version: it was 3 GB after 21
# versions). When the manifest gives addresses under /releases/download/, the files of v<version>/ become the
# assets of the GitHub Release "v<version>", and main only receives the manifest and its signature. A manifest
# with the former addresses (raw.githubusercontent.com/.../main/v<version>/) is published as before: main moves
# forward to the branch, files included.
#
#   publier.sh            publish the release of the branch
#   publier.sh --essai    test: create a release with a small file, read it back by its public address, delete it
#   publier.sh --etiquettes  maintenance: move the tag of the release named by beta.json to the head of main
#                         (used once, after the history was restarted on 23/12/2026; the assets are not touched)
#
# Order: the release and its assets first, checked by their public address against the checksums of the manifest;
# main last. If anything fails before, main is not touched and no installed copy sees the new version.
# Environment: GH_TOKEN (releases), BMS_GLASS_SIGN_KEY (signer.sh), DISCORD_RELEASE_WEBHOOK (announcement).
set -eu
REPO="${GITHUB_REPOSITORY:-FuchyBe/BMS-CPD-releases}"
T="${RUNNER_TEMP:-/tmp}"
sum() { sha256sum "$1" | cut -d' ' -f1; }
# fetch <url> <file>: the public address, as an installed copy reads it (the asset can take a few seconds to appear)
fetch() { curl -sSfL --retry 8 --retry-delay 5 --retry-all-errors -o "$2" "$1"; }

if [ "${1:-}" = "--essai" ]; then
  TAG="essai-${GITHUB_RUN_ID:-$$}"
  date -u > "$T/essai.txt"; head -c 200000 /dev/urandom | base64 >> "$T/essai.txt"
  gh release create "$TAG" "$T/essai.txt" --repo "$REPO" --target main --title "Essai (supprimé aussitôt)" --notes "Essai automatique de publication, supprimé aussitôt." --prerelease
  ok=0
  fetch "https://github.com/$REPO/releases/download/$TAG/essai.txt" "$T/essai.back" && [ "$(sum "$T/essai.txt")" = "$(sum "$T/essai.back")" ] && ok=1
  gh release delete "$TAG" --repo "$REPO" --cleanup-tag --yes
  [ "$ok" = 1 ] || { echo "essai: the asset read back is not the file sent"; exit 1; }
  echo "essai OK: release created, asset read back by its public address, release deleted"
  exit 0
fi

if [ "${1:-}" = "--etiquettes" ]; then
  git fetch -q origin main
  HEAD_MAIN=$(git rev-parse origin/main)
  git show origin/main:beta.json > "$T/beta.json"
  TAG="v$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' "$T/beta.json")"
  gh release view "$TAG" --repo "$REPO" >/dev/null || { echo "no release $TAG"; exit 1; }
  OLD=$(gh api "repos/$REPO/git/ref/tags/$TAG" --jq .object.sha)
  gh api -X PATCH "repos/$REPO/git/refs/tags/$TAG" -f sha="$HEAD_MAIN" -F force=true >/dev/null
  echo "$TAG: $OLD -> $HEAD_MAIN"
  exit 0
fi

git fetch -q origin main
git merge-base --is-ancestor origin/main HEAD || { echo "a-signer is not ahead of main"; exit 1; }
# the scripts of main are used, never those of the branch being signed
git show origin/main:.github/scripts/signer.sh > "$T/signer.sh"
git show origin/main:.github/scripts/annonce-discord.sh > "$T/annonce.sh"
if ! git diff --quiet origin/main HEAD -- .github; then echo "a release must not change .github"; exit 1; fi
LIST=""
for M in beta.json stable.json; do
  [ -f "$M" ] || continue
  git diff --quiet origin/main HEAD -- "$M" || LIST="$LIST $M"
done
[ -n "$LIST" ] || { echo "no manifest changed: nothing to sign"; exit 1; }
git show origin/main:beta.json > "$T/before.json" 2>/dev/null || true

REL=""
for M in $LIST; do
  case "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("url", ""))' "$M")" in
    "https://github.com/$REPO/releases/download/"*) REL="$REL $M";;
  esac
done

if [ -z "$REL" ]; then
  # former form: the files stay in the repository, main moves forward to the branch
  sh "$T/signer.sh" $LIST
  for M in $LIST; do git add "$M.sig"; done
  git -c user.name="BMS Glass" -c user.email=bms-cpd@users.noreply.github.com commit -qm "signature:$LIST"
  git push -q origin HEAD:main
else
  [ "$REL" = "$LIST" ] || { echo "manifests of both forms in one release:$LIST"; exit 1; }
  for M in $LIST; do
    V=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' "$M")
    TAG="v$V"; D="v$V"
    [ -d "$D" ] || { echo "no folder $D on the branch"; exit 1; }
    # every address of the manifest names a file of the folder, under this tag; the two checksums match
    python3 - "$M" "$D" "https://github.com/$REPO/releases/download/$TAG/" > "$T/urls.txt" <<'PY'
import hashlib, json, os, sys
m = json.load(open(sys.argv[1], encoding="utf-8")); d, base = sys.argv[2], sys.argv[3]
sha = {"url": m.get("sha256", ""), "setup_url": m.get("setup_sha256", "")}
for k, u in m.items():
    if not k.endswith("url") or not u:
        continue
    if not u.startswith(base):
        sys.exit(f"{k}: {u} is not under {base}")
    f = os.path.join(d, u[len(base):])
    if "/" in u[len(base):] or not os.path.isfile(f):
        sys.exit(f"{k}: no file {f}")
    h = hashlib.sha256(open(f, "rb").read()).hexdigest()
    if k in sha and sha[k] != h:
        sys.exit(f"{k}: checksum of the manifest {sha[k]} is not that of {f} ({h})")
    print(u, h)
PY
    python3 -c 'import json,sys; m=json.load(open(sys.argv[1], encoding="utf-8")); print((m.get("notes_en") or m.get("notes") or "").strip())' "$M" > "$T/notes.md"
    if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
      gh release upload "$TAG" "$D"/* --repo "$REPO" --clobber
    else
      gh release create "$TAG" "$D"/* --repo "$REPO" --target main --title "BMS Glass $V" --notes-file "$T/notes.md" --latest
    fi
    # what the public addresses serve is what the manifest promises
    while read -r U H; do
      fetch "$U" "$T/asset"
      [ "$(sum "$T/asset")" = "$H" ] || { echo "$U does not serve the file of the release"; exit 1; }
      echo "checked $U"
    done < "$T/urls.txt"
  done
  # main: the manifest and its signature only
  mkdir -p "$T/m"; for M in $LIST; do cp "$M" "$T/m/$M"; done
  git checkout -q --detach origin/main
  for M in $LIST; do cp "$T/m/$M" "$M"; done
  sh "$T/signer.sh" $LIST
  for M in $LIST; do git add "$M" "$M.sig"; done
  git -c user.name="BMS Glass" -c user.email=bms-cpd@users.noreply.github.com commit -qm "publication:$LIST"
  git push -q origin HEAD:main
fi
git push -q origin --delete a-signer
case "$LIST" in *beta.json*) sh "$T/annonce.sh" beta.json "$T/before.json" || echo "announcement not posted";; esac
