# syntax=docker/dockerfile:1.29@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# SPDX-License-Identifier: Apache-2.0

# cosign is built from source with the `pkcs11key` build tag (CGO enabled) so that
# `cosign sign-blob` / `verify-blob` can drive a PKCS#11 token (SoftHSM2) directly.
# The official ghcr.io/sigstore/cosign image is distroless and NOT built with this tag.
#
# NOTE Only the `pkcs11key` tag is used. The `pivkey` tag (YubiKey PIV / smart-card)
# is intentionally omitted — it requires libpcsclite and is not needed for PKCS#11.

# renovate: datasource=github-releases depName=sigstore/cosign
ARG COSIGN_VERSION=v3.1.7

FROM golang:1.27-bookworm@sha256:d4287285014a0f2664e06158c254c19ac707abbdc2120e66cf6a5b6b6d29ed8f AS build-cosign

ARG COSIGN_VERSION
ARG TARGETOS=linux
ARG TARGETARCH

WORKDIR /src

RUN git clone --depth 1 --branch "${COSIGN_VERSION}" https://github.com/sigstore/cosign /src/cosign

WORKDIR /src/cosign

# pkcs11key requires cgo (it dlopens the PKCS#11 module at runtime).
RUN CGO_ENABLED=1 GOOS="${TARGETOS}" GOARCH="${TARGETARCH}" \
    go build -trimpath -tags=pkcs11key -o /out/cosign ./cmd/cosign

FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS runtime-cosign

ARG USER_GID=10001
ARG USER_UID=10001

LABEL org.opencontainers.image.title="cosign PKCS#11 signer" \
    org.opencontainers.image.description="Minimal cosign runtime built with the pkcs11key tag for a mounted or network-provided PKCS#11 module" \
    org.opencontainers.image.source="https://github.com/sentenz/template-k8s" \
    org.opencontainers.image.documentation="https://github.com/sentenz/template-k8s/blob/main/container/softhsm/README.md" \
    org.opencontainers.image.licenses="Apache-2.0" \
    org.opencontainers.image.vendor="sentenz"

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid "${USER_GID}" cosign \
    && useradd --uid "${USER_UID}" --gid "${USER_GID}" --create-home --home-dir /home/cosign cosign \
    && mkdir -p /workspace \
    && chown "${USER_UID}:${USER_GID}" /workspace

COPY --from=build-cosign --chmod=0755 /out/cosign /usr/local/bin/cosign

WORKDIR /workspace

USER ${USER_UID}:${USER_GID}

CMD ["/bin/bash"]

FROM runtime-cosign AS runtime-softhsm

USER root

LABEL org.opencontainers.image.title="cosign + SoftHSM2" \
    org.opencontainers.image.description="cosign built with the pkcs11key tag plus SoftHSM2/opensc for HSM-backed (PKCS#11) blob signing and verification" \
    org.opencontainers.image.source="https://github.com/sentenz/template-k8s" \
    org.opencontainers.image.documentation="https://github.com/sentenz/template-k8s/blob/main/container/softhsm/README.md" \
    org.opencontainers.image.licenses="Apache-2.0" \
    org.opencontainers.image.vendor="sentenz" \
    io.k8s.tools.selection="cosign,softhsm2,pkcs11-tool"

# softhsm2  -> the PKCS#11 module (libsofthsm2.so) + softhsm2-util (token init)
# opensc    -> pkcs11-tool (keypairgen, list-objects, public-key export)
# ca-certs  -> TLS for any registry access
# curl      -> artifact I/O against the GitHub generic package registry
#              (the in-cluster signing/ceremony Jobs fetch the blob and push the
#              bundle + public key themselves — no kubectl cp)
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    opensc \
    softhsm2 \
    && rm -rf /var/lib/apt/lists/*

# SoftHSM token directory. The host token dir is bind-mounted here so the token
# (and its non-exportable private key) persists across container runs.
ENV SOFTHSM2_CONF=/etc/softhsm/softhsm2.conf

# Point SoftHSM at the mounted token directory. The config holds only a path
# (no secrets). The parent dirs ship as 0750/0770 root:softhsm, which blocks
# traversal for the host user, so open them up (0755) to allow running as the
# host user (the token dir itself is bind-mounted and host-owned).
RUN printf 'directories.tokendir = /var/lib/softhsm/tokens\nobjectstore.backend = file\n' \
    > /etc/softhsm/softhsm2.conf \
    && chmod 0644 /etc/softhsm/softhsm2.conf \
    && chmod 0755 /etc/softhsm /var/lib/softhsm \
    && mkdir -p /var/lib/softhsm/tokens \
    && chmod 0755 /var/lib/softhsm/tokens

WORKDIR /workspace

USER ${USER_UID}:${USER_GID}

CMD ["/bin/bash"]
