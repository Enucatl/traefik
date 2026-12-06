# Traefik with ML-DSA support

This fork builds Traefik v3.8 with Go 1.27.3 and embeds the complete upstream
dashboard. The publishing workflow pins the compiler to preserve ML-DSA
mutual TLS with OpenSSL until a newer compatible Go toolchain is available.

```sh
docker pull ghcr.io/enucatl/traefik:latest
```

`main` merges updates from `traefik/traefik`'s `v3.8` branch daily at 04:43 UTC.
Pushes to `main` and manual runs also build and test the image. The daily job
updates `main` only after the updated image passes its checks. A merge conflict
or failed check prevents publication, preserving the previous image.

Only `latest` is published. Image labels record the fork revision; use the
image digest when a deployment needs a fixed build. The image targets Linux
amd64, matching the current Atlas host. Following upstream `v3.8` includes
maintenance changes before they appear in a release.

The pipeline builds the complete dashboard and runs unit tests and the HTTPS integration suite.
The mutual TLS test runs against both RSA and ML-DSA-44 PEM fixtures. It checks server
certificate verification, accepts clients signed by either trusted CA, and rejects
missing client certificates and clients signed by an untrusted CA.
Before publishing, OpenSSL probes the packaged image with a freshly generated
ML-DSA-44 client certificate and CA. It requires HTTP 200 with the certificate
and a TLS certificate-required alert without it.
The ML-DSA-44 examples are in `integration/fixtures/https/mldsa/`; regenerate them
with `integration/fixtures/https/generate_cert.sh` using OpenSSL 3.5 or newer.

Go requires ML-DSA private keys encoded with the seed only. Convert OpenSSL's
default key encoding before configuring Traefik:

```sh
openssl pkey -provparam ml-dsa.output_formats=seed-only -in server.key -out server-seed.key
```

To build and check locally, use Go 1.27.3 with `GOTOOLCHAIN=local`.

```sh
make binary-linux-amd64
make test-unit
make test-integration TESTFLAGS='-run TestHTTPSSuite'
docker build --build-arg TARGETPLATFORM=linux/amd64 -t traefik-mldsa:local .
bash script/test-mldsa-mtls.sh traefik-mldsa:local
```
