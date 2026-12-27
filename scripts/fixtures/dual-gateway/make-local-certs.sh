#!/bin/bash
set -eu
umask 077
# Always generate the private key outside the source tree.
dir=$(mktemp -d "${TMPDIR:-/tmp}/inkbot-gateway.XXXXXX")
cd "$dir"
openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 2 -keyout ca.key -out ca.crt -subj "/CN=InkBot Disposable Loopback QA CA" -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' -addext 'keyUsage=critical,keyCertSign,cRLSign' 2>/dev/null
trap 'rm -f ca.key server.csr' EXIT
openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj "/CN=localhost" 2>/dev/null
cat >server.ext <<'EXT'
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost, IP:127.0.0.1, IP:::1
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid, issuer
EXT
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -set_serial 101 -days 1 -sha256 -out server.crt -extfile server.ext
openssl x509 -in ca.crt -outform DER -out ca.der
echo "$dir"
