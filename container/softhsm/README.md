# SoftHSM

Containernization of the Key-based Signing with HSM (PKCS#11) using SoftHSM for Kubernetes.

- [1. Image (Sigstore/Cosign + SoftHSM2)](#1-image-sigstorecosign--softhsm2)
- [2. Build](#2-build)
- [3. Usage](#3-usage)

## 1. Image (Sigstore/Cosign + SoftHSM2)

A container image for **HSM-backed (PKCS#11) blob signing and verification** with
cosign. It bundles:

- **cosign** (v3.1.4) built from source with the `pkcs11key` build tag (CGO
  enabled) — the official `ghcr.io/sigstore/cosign` image is distroless and is
  **not** built with that tag, so it cannot drive a PKCS#11 token.
- **SoftHSM2** — a software PKCS#11 token (a testing stand-in for a hardware
  HSM) providing the module (`libsofthsm2.so`) and `softhsm2-util`.
- **OpenSC** — `pkcs11-tool` for key-pair generation, object listing, and public
  key export.

Only the `pkcs11key` build tag is used. The `pivkey` tag (YubiKey PIV /
smart-card) is intentionally omitted — it requires `libpcsclite` and is not
needed for PKCS#11.

## 2. Build

```bash
make sscs-hsm-image          # staging: cosign + SoftHSM2
make sscs-hsm-pkcs11-image   # minimal Cosign PKCS#11 runtime

# Minimal production signer image:
docker build --target runtime-cosign \
  -t sscs-cosign-pkcs11:prod \
  -f container/softhsm/Dockerfile container/softhsm/

# Explicit staging image:
docker build --target runtime-softhsm \
  -t sscs-cosign-softhsm:dev \
  -f container/softhsm/Dockerfile container/softhsm/
```

`runtime-cosign` contains Cosign and the PKCS#11 runtime dependencies, but no
private key or SoftHSM module. Mount a production PKCS#11 module and configure
`SSCS_HSM_MODULE` to its in-container path. `runtime-softhsm` additionally
contains SoftHSM2/OpenSC and is intended only for staging and local testing.

## 3. Usage

The image is consumed by the `sscs-hsm-*` / `sscs-cosign-*-blob-hsm` Makefile
targets (see `infrastructure/services/sigstore/README.md`, §2.4). The host
SoftHSM token directory (`.local/sscs/softhsm/tokens/`, gitignored) is
bind-mounted to `/var/lib/softhsm/tokens` so the token — and its
non-exportable private key — persists across container runs.

The container runs as the host user, so the image opens up the SoftHSM
directories (`/etc/softhsm`, `/var/lib/softhsm`) to `0755` and makes
`softhsm2.conf` world-readable (the config holds only a path, no secrets).

> [!NOTE]
> SoftHSM is a **testing** stand-in for a real HSM. The PKCS#11 interface is identical to a hardware HSM — for production, point `SSCS_HSM_MODULE` at a real PKCS#11 module and the same cosign flow works unchanged.
