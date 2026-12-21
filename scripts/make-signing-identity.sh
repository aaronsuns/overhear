#!/bin/bash
# Makes a self-signed code-signing certificate, "overhear local signing", in your login keychain,
# for builds of overhear on this Mac. macOS keeps permissions (microphone, system audio, calendar)
# per signing identity, so with it a rebuilt app keeps them; ad-hoc builds are asked again after
# every build. Run once. macOS asks for your password once, to trust the certificate for signing.
set -euo pipefail
NAME="overhear local signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -qF "\"$NAME\""; then
    echo "\"$NAME\" is already set up."
    exit 0
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if ! security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    cat > "$WORK/req.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/req.cnf" \
        -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
    # The keychain imports keys only from a password-protected bundle; this one is thrown away.
    PASS=$(openssl rand -hex 12)
    LEGACY=""
    openssl pkcs12 -help 2>&1 | grep -q -- "-legacy" && LEGACY="-legacy"   # OpenSSL 3
    openssl pkcs12 -export $LEGACY -name "$NAME" -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
        -out "$WORK/id.p12" -passout "pass:$PASS"
    security import "$WORK/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
fi

security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$WORK/trust.pem"
echo "macOS now asks for your password to trust \"$NAME\" for code signing."
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/trust.pem"
security find-identity -v -p codesigning | grep -F "\"$NAME\"" && echo "Done. scripts/build-app.sh signs with it from now on."
