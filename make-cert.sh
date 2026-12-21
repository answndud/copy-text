#!/bin/sh
# Creates a self-signed code signing certificate in the login keychain, once per Mac.
# build.sh signs with it when present, so macOS keeps the screen recording permission across rebuilds.
# The certificate only identifies builds made on this Mac; it is not trusted by anyone else.
set -e

NAME="CopyText Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "'$NAME' already exists in the login keychain."
    exit 0
fi

# The system's LibreSSL writes a PKCS#12 file that `security import` reads; newer OpenSSL builds may not.
OPENSSL=/usr/bin/openssl
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
PASS=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
    -keyout "$WORK/signing.priv" -out "$WORK/signing.crt" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$WORK/signing.priv" -in "$WORK/signing.crt" \
    -name "$NAME" -out "$WORK/signing.p12" -passout "pass:$PASS"
# -T lets codesign use the private key without asking each time.
security import "$WORK/signing.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign

echo "Created '$NAME'. Run ./build.sh to sign with it."
