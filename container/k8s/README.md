# K8s

Containerization of the Kubernetes CLIs for Kubernetes.

- [1. Image](#1-image)
- [2. Build](#2-build)
- [3. Run](#3-run)
- [4. Security model](#4-security-model)
- [5. Publication](#5-publication)

## 1. Image

The Container image is a multi-architecture Kubernetes client containing verified, pinned releases of:

- `kubectl` v1.37.4
- Kustomize v5.8.3
- kind v0.33.0
- Helm v4.3.3

The image is a client-side tool environment. It does not replace `kindest/node`, which remains the Kubernetes node image used by clusters created with kind.

## 2. Build

```bash
docker build \
  --tag ghcr.io/sentenz/k8s:latest \
  --file container/k8s/Dockerfile \
  .
```

Alternatively, use the Make target:

```bash
make container-docker-build
```

The multi-stage build uses a digest-pinned Go 1.27.3 builder to compile
immutable Kind and Kustomize module versions with their locked dependencies.
It invokes `scripts/bootstrap.sh` for `kubectl` and Helm, using
architecture-specific, source-controlled SHA-256 checksums for the official
release artifacts. Alpine images and APK package versions are pinned; package
upgrades are applied by updating and reviewing the base and package pins rather
than resolving mutable upgrades during each build.

## 3. Run

```bash
docker run --rm ghcr.io/sentenz/k8s:latest kubectl version --client
docker run --rm ghcr.io/sentenz/k8s:latest kustomize version
docker run --rm ghcr.io/sentenz/k8s:latest kind version
docker run --rm ghcr.io/sentenz/k8s:latest helm version --short
```

With no arguments, the container opens a Bash shell.

Create the repository development cluster with the host Docker daemon:

```bash
docker run --rm \
  --user root \
  --network host \
  --volume /var/run/docker.sock:/var/run/docker.sock \
  --volume "$PWD:/workspace" \
  --workdir /workspace \
  ghcr.io/sentenz/k8s:latest \
  kind create cluster \
  --name template-k8s \
  --config config/kind-cluster.yaml
```

## 4. Security model

Downloads require HTTPS, HTTPS-only redirects, TLS 1.2 or newer, fail-closed HTTP behavior, bounded retries, and an explicit connection timeout. Versions and checksum formats are validated. Downloaded binaries use approved SHA-256 checksums for each supported architecture, while compiled tools use immutable module versions and Go's dependency checksum verification. No upstream installation script is piped into a shell. Tool binaries are root-owned and non-writable by the runtime identity.

> [!NOTE]
> The runtime image uses the unprivileged `k8s` user by default. Mounting `/var/run/docker.sock` grants effectively privileged control over the host Docker daemon and requires an explicit user override when the socket is owned by root. It is not a sandbox or least-privilege boundary. Do not expose the socket to untrusted pull-request code or untrusted images. Prefer isolated or ephemeral runners for containerized kind execution.

## 5. Publication

The repository's GitHub pipeline delegates image construction to an external
Kaniko component configured in `CI/CD`. Before promotion, the release
pipeline must be verified for each target platform to produce immutable
digest-addressed artifacts, smoke-test the four CLI binaries, enforce the
vulnerability policy, and retain matching SBOM, provenance, signature, and
admission evidence. Those controls are supplied outside this Dockerfile and
are not established by a source-only review.
