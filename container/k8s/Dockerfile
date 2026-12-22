# syntax=docker/dockerfile:1.29@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# SPDX-License-Identifier: Apache-2.0

FROM alpine/k8s:1.38.0@sha256:458c9a0c7d1d2b41405b932f03a55d0564b303d29ef65b6e7fbfdd0c989b47a9 AS tools-k8s

FROM alpine/helm:4.3.3@sha256:7a67b35df96f2ebc295072d4748a82853224c8ea70eed5aaddc107482d0589ba AS tools-helm

FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS tools-kind

# renovate: datasource=github-releases depName=kubernetes-sigs/kind
ARG KIND_VERSION=v0.33.0
ARG TARGETOS=linux
ARG TARGETARCH

RUN apk upgrade --no-cache \
    && apk add --no-cache \
    bash \
    ca-certificates \
    coreutils \
    curl

COPY --chmod=0755 scripts/bootstrap.sh /usr/local/bin/bootstrap.sh

RUN INSTALL_DIR=/opt/k8s/bin \
    KIND_VERSION="${KIND_VERSION}" \
    TARGETOS="${TARGETOS}" \
    TARGETARCH="${TARGETARCH}" \
    /usr/local/bin/bootstrap.sh --tool kind

FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS runtime

LABEL org.opencontainers.image.title="Kubernetes Toolchain" \
    org.opencontainers.image.description="Pinned Kubernetes command-line toolchain for local and CI workflows" \
    org.opencontainers.image.source="https://github.com/sentenz/template-k8s" \
    org.opencontainers.image.documentation="https://github.com/sentenz/template-k8s/blob/main/container/k8s/README.md" \
    org.opencontainers.image.licenses="Apache-2.0" \
    org.opencontainers.image.vendor="sentenz" \
    io.k8s.tools.selection="kubectl,kustomize,kind,helm"

RUN apk upgrade --no-cache \
    && apk add --no-cache \
    bash \
    ca-certificates

ARG USER_GID=10001
ARG USER_UID=10001

ENV HOME=/home/k8s

RUN test "${USER_UID}" -gt 0 \
    && test "${USER_GID}" -gt 0 \
    && addgroup -S -g "${USER_GID}" k8s \
    && adduser -S -D -h "${HOME}" -G k8s -u "${USER_UID}" k8s \
    && mkdir -p "${HOME}" /workspace \
    && chown -R "${USER_UID}:${USER_GID}" "${HOME}" /workspace \
    && chmod 0750 "${HOME}" \
    && chmod 0755 /workspace

COPY --from=tools-k8s --link --chown=0:0 --chmod=0555 /usr/bin/kubectl /usr/local/bin/
COPY --from=tools-k8s --link --chown=0:0 --chmod=0555 /usr/bin/kustomize /usr/local/bin/
COPY --from=tools-helm --link --chown=0:0 --chmod=0555 /usr/bin/helm /usr/local/bin/helm
COPY --from=tools-kind --link --chown=0:0 --chmod=0555 /opt/k8s/bin/kind /usr/local/bin/kind

WORKDIR /workspace
USER ${USER_UID}:${USER_GID}
CMD ["/bin/bash"]
