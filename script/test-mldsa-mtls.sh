#!/usr/bin/env bash
set -euo pipefail

image=${1:?Usage: bash script/test-mldsa-mtls.sh IMAGE}
fixtures=$(mktemp -d)
server=
trap 'if [[ -n $server ]]; then docker rm -fv "$server" >/dev/null; fi; rm -rf "$fixtures"' EXIT

docker run --rm --userns=host -i -v "$fixtures:/fixtures" -w /fixtures alpine:3.24 sh -eu <<'SH'
apk add --quiet --no-cache openssl
openssl req -x509 -newkey ML-DSA-44 -noenc -subj /CN=Test-Client-CA -days 1 \
    -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign \
    -keyout client-ca.key -out client-ca.crt
openssl req -new -newkey ML-DSA-44 -noenc -subj /CN=Test-Client \
    -keyout client.key -out client.csr
printf '%s\n' 'extendedKeyUsage=clientAuth' 'keyUsage=critical,digitalSignature' > client.ext
openssl x509 -req -in client.csr -CA client-ca.crt -CAkey client-ca.key \
    -days 1 -extfile client.ext -out client.crt
openssl verify -purpose sslclient -CAfile client-ca.crt client.crt
openssl req -x509 -newkey EC -pkeyopt ec_paramgen_curve:P-256 -noenc -subj /CN=localhost \
    -days 1 -addext subjectAltName=DNS:localhost -keyout server.key -out server.crt
SH

cat > "$fixtures/dynamic.yaml" <<'YAML'
http:
  routers:
    ping:
      rule: Path(`/ping`)
      entryPoints: [websecure]
      service: ping@internal
      tls: {}
tls:
  certificates:
    - certFile: /fixtures/server.crt
      keyFile: /fixtures/server.key
  options:
    default:
      minVersion: VersionTLS13
      clientAuth:
        caFiles: [/fixtures/client-ca.crt]
        clientAuthType: RequireAndVerifyClientCert
YAML

server=$(docker run --rm --userns=host -d -v "$fixtures:/fixtures:ro" "$image" \
    --entrypoints.websecure.address=127.0.0.1:8443 --ping --ping.manualrouting \
    --providers.file.filename=/fixtures/dynamic.yaml)

if ! docker run --rm --userns=host -i --network "container:$server" \
    -v "$fixtures:/fixtures:ro" -w /fixtures alpine:3.24 sh -eu <<'SH'
apk add --quiet --no-cache openssl
openssl version

request() {
    printf 'GET /ping HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' |
        timeout 5 openssl s_client -quiet -tls1_3 -connect 127.0.0.1:8443 -servername localhost \
            -verify_hostname localhost -verify_return_error -CAfile server.crt "$@"
}

for attempt in $(seq 1 20); do
    if request -cert client.crt -key client.key > /tmp/response 2>/tmp/client-error; then
        break
    fi
    if ! grep -qi 'connection refused' /tmp/client-error || [ "$attempt" = 20 ]; then
        cat /tmp/client-error >&2
        exit 1
    fi
    sleep 1
done
grep -E '^HTTP/1\.1 200 ' /tmp/response

if request > /tmp/response 2>/tmp/client-error ||
    ! grep -qi 'alert certificate required' /tmp/client-error; then
    cat /tmp/response /tmp/client-error >&2
    exit 1
fi
grep -i 'alert certificate required' /tmp/client-error
SH
then
    docker logs "$server" >&2
    exit 1
fi
