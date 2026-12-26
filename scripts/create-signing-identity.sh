#!/usr/bin/env bash
# Creates a self-signed code signing certificate in the login keychain.
# macOS ties Accessibility and Input Monitoring to the signature of the app, so
# signing every local build with the same certificate keeps them across rebuilds.
# It is trusted by nobody else and is not a replacement for a Developer ID.
set -euo pipefail

NAME="mx3-lite Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "\"$NAME\" already exists in the login keychain. Nothing was changed."
  exit 0
fi

umask 077
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

cat > "$TEMP_DIR/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $NAME
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF

# The passphrase only protects the file until it is imported below.
PASSPHRASE="$(/usr/bin/openssl rand -hex 16)"
export PASSPHRASE
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
  -config "$TEMP_DIR/cert.conf" -keyout "$TEMP_DIR/key.pem" -out "$TEMP_DIR/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$TEMP_DIR/key.pem" \
  -in "$TEMP_DIR/cert.pem" -out "$TEMP_DIR/identity.p12" -passout env:PASSPHRASE

# -x: the private key cannot be exported again. -T: only codesign may ask for it.
security import "$TEMP_DIR/identity.p12" -k "$KEYCHAIN" -P "$PASSPHRASE" -x -T /usr/bin/codesign >/dev/null

echo "Created \"$NAME\" in the login keychain."
echo "macOS may ask for your password at the next build. Choose Always Allow."
echo "To undo this, delete the certificate and its key in Keychain Access."
