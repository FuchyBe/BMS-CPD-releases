#!/bin/sh
# Signs update manifests of BMS Glass (beta.json, stable.json) with the Ed25519 key of the project.
#   signer.sh <manifest>...
# The private key (PEM PKCS#8, as written by tools/signkey of the private repository) is read from the environment
# variable BMS_GLASS_SIGN_KEY, a secret of this repository: it is never written in the repository or in the log.
# Writes <manifest>.sig: base64 of the signature of the exact bytes of the manifest, then a line feed — the same
# file as tools/signkey -sign. Refuses a key that is not one of the two keys the installed copies trust.
set -eu
TRUSTED="bcbad9883fc7733207530e6da0136934ada2aea5c0bc771e7d10b5a8a143d247 716e6b8a600642def040562fe084df54a9e9d9491d1a49dbbd119914f0614fa9"
[ -n "${BMS_GLASS_SIGN_KEY:-}" ] || { echo "secret BMS_GLASS_SIGN_KEY missing: nothing signed"; exit 1; }
umask 077
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
printf '%s\n' "$BMS_GLASS_SIGN_KEY" | tr -d '\r' > "$D/k.pem"
openssl pkey -in "$D/k.pem" -noout 2>/dev/null || { echo "the secret is not a private key in PEM format (paste the whole file, BEGIN and END lines included)"; exit 1; }
PUB=$(openssl pkey -in "$D/k.pem" -pubout -outform DER | tail -c 32 | od -An -tx1 | tr -d ' \n')
case " $TRUSTED " in *" $PUB "*) ;; *) echo "this key ($PUB) is not one of the keys of BMS Glass: nothing signed"; exit 1;; esac
openssl pkey -in "$D/k.pem" -pubout -out "$D/pub.pem"
for M in "$@"; do
  [ -f "$M" ] || { echo "no such manifest: $M"; exit 1; }
  openssl pkeyutl -sign -inkey "$D/k.pem" -rawin -in "$M" -out "$D/sig.bin"
  openssl pkeyutl -verify -pubin -inkey "$D/pub.pem" -rawin -in "$M" -sigfile "$D/sig.bin" >/dev/null
  { base64 -w0 "$D/sig.bin"; echo; } > "$M.sig"
  echo "signed $M with the key $(printf %s "$PUB" | cut -c1-8)…"
done
