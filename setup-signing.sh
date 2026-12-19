#!/bin/zsh
# One-time: makes a local self-signed code-signing identity in its own keychain, so every build of
# Pedals has the same signature and macOS keeps its Accessibility and Automation permissions.
# The keychain holds nothing else; its password only guards this throwaway key.
set -euo pipefail
KC=~/Library/Keychains/pedals-signing.keychain-db
PW=pedals-local-signing
NAME="Pedals Local Signing"

if security find-certificate -c "$NAME" $KC >/dev/null 2>&1; then echo "Signing identity already exists."; exit 0; fi

T=$(mktemp -d); trap 'rm -rf $T' EXIT
cat > $T/cfg <<CFG
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CFG
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config $T/cfg -keyout $T/key.pem -out $T/cert.pem 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey $T/key.pem -in $T/cert.pem -out $T/id.p12 -passout pass:$PW

[ -f $KC ] || security create-keychain -p $PW $KC
security set-keychain-settings $KC
security unlock-keychain -p $PW $KC
security import $T/id.p12 -k $KC -P $PW -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $PW $KC >/dev/null
echo "Created signing identity '$NAME'."
