#!/bin/zsh
# One-time setup: creates a self-signed code-signing certificate in the login keychain.
#
# Why: macOS keeps privacy permissions (Desktop, Downloads, Dropbox...) per code signature.
# Ad-hoc signatures change on every build, so each rebuild looked like a new app and
# lost every permission. Signing all builds with this certificate keeps them.
#
# Remove it with: security delete-identity -c "GrosView Local Signing"
set -euo pipefail

NAME="GrosView Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Certificate \"$NAME\" already exists."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# Throwaway password: the .p12 only lives in $TMP until it is imported.
PASS="$(openssl rand -hex 16)"

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
# Legacy algorithms: the macOS keychain cannot import OpenSSL 3's default PKCS#12 encryption.
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -passout "pass:$PASS" -out "$TMP/identity.p12"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign

echo "Created \"$NAME\"."
