# Sigstore

Sigstore is modeled as an infrastructure-managed platform capability and therefore lives under `infrastructure/services/`. It provides self-hosted, cryptographically verifiable signing and verification of software artifacts and OCI container images.

- [1. Components](#1-components)
- [2. Prerequisites for Registry](#2-prerequisites-for-registry)
- [3. Details](#3-details)
  - [3.1. 2.1 Insights](#31-21-insights)
  - [3.2. 2.2 Instructions](#32-22-instructions)
  - [3.3. 2.3 Usage](#33-23-usage)
    - [3.3.1. GitHub OIDC identity (opt-in)](#331-github-oidc-identity-opt-in)
    - [3.3.2. SLSA provenance attestation](#332-slsa-provenance-attestation)
  - [3.4. 2.4 Signing \& Verification Flows](#34-24-signing--verification-flows)
- [4. Stage and production secrets](#4-stage-and-production-secrets)
  - [4.1. Certificates and Public Keys](#41-certificates-and-public-keys)
  - [Public Keys](#public-keys)
  - [Keyless Certificates](#keyless-certificates)
- [5. Troubleshooting](#5-troubleshooting)
  - [5.1. CTLog resync for Keyless Signing](#51-ctlog-resync-for-keyless-signing)
  - [5.2. Prevent CA rotation with a pre-seeded CA](#52-prevent-ca-rotation-with-a-pre-seeded-ca)

## 1. Components

| Component    | Namespace           | Role                                                                                                                   |
| ------------ | ------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| **Fulcio**   | `fulcio-system`     | Free code-signing Certificate Authority. Issues short-lived signing certificates to identities authenticated via OIDC. |
| **ctlog**    | `ctlog-system`      | Fulcio's Certificate Transparency log (a Trillian-backed log of issued certificates).                                  |
| **Rekor**    | `rekor-system`      | Transparency log and timestamping server for signatures and attestations.                                              |
| **Trillian** | `trillian-system`   | Append-only, verifiable log backend shared by Rekor and ctlog (log server + log signer).                               |
| **MySQL**    | `mysql-sigstore`    | Dedicated database for the Trillian log and the Rekor search index.                                                    |
| **Registry** | `sigstore-registry` | OCI registry (Container Registry) that stores signed images and their cosign signatures.                               |

```plaintext
cosign ──OIDC──▶ Fulcio ──issues cert──▶ ctlog (Trillian log)
   │
   ├──signs/attests──▶ Rekor ──appends entry──▶ Trillian log ──▶ MySQL
   │
   └──pushes image + signature──▶ Registry (Container Registry)
```

The base owns the four Sigstore service namespaces (`fulcio-system`, `ctlog-system`, `rekor-system`, `trillian-system`). Each environment overlay owns the two Helm releases (`fulcio`, `rekor`) and their values, plus its registry configuration. The `rekor` release pulls in the `trillian` subchart; the `fulcio` release pulls in the `ctlog` subchart.

> [!NOTE]
> All environments use the **Container Registry** (public CA): **development** and **stage** use `github.com`; **production** uses `github.com`. Authenticate with `docker login <host>`. See [Prerequisites for Registry](#prerequisites-for-registry).

## 2. Prerequisites for Registry

All environments use the **Container Registry** (public CA — no self-signed cert, no hosts-file entry, no in-cluster registry workload). The Makefile selects the host automatically from `K8S_ENV`:

| Environment | Registry host |
| ----------- | ------------- |
| `dev`       | `github.com`  |
| `stage`     | `github.com`  |
| `prod`      | `github.com`  |

Each overlay declares its registry host in a `registry-config` ConfigMap (namespace `sigstore-registry`) and expects an externally-supplied `registry-pull` imagePullSecret (`kubernetes.io/dockerconfigjson`).

```bash
# 1. Log in with a GitHub token (read/write scope for the container registry)
docker login github.com -u <github-user> -p <github-token>   # dev + stage
docker login github.com      -u <github-user> -p <github-token>   # prod

# 2. Build and push to a GitHub project path (dev example)
make container-docker-build CONTAINER_IMAGE=github.com/<group>/<project> CONTAINER_TAG=<tag>
make container-docker-push  CONTAINER_IMAGE=github.com/<group>/<project> CONTAINER_TAG=<tag>

# 3. Sign / verify (supply the GitHub credentials to the cosign targets)
make sscs-cosign-sign IMAGE=github.com/<group>/<project>:<tag> \
  K8S_ENV=dev GITHUB_REGISTRY_USER=<github-user> GITHUB_REGISTRY_PASSWORD=<github-token>
make sscs-cosign-verify-image IMAGE=github.com/<group>/<project>:<tag> \
  K8S_ENV=dev GITHUB_REGISTRY_USER=<github-user> GITHUB_REGISTRY_PASSWORD=<github-token>
```

> [!NOTE]
> `SSCS_REGISTRY_USER`/`SSCS_REGISTRY_PASSWORD` default to the `GITHUB_REGISTRY_USER`/`GITHUB_REGISTRY_PASSWORD` environment variables in all environments. Pass them on the make command line (or export them) so cosign can authenticate to the registry. `docker build`/`docker push` (and any in-cluster image pull) also require the `docker login` above.

## 3. Details

### 3.1. 2.1 Insights

- The Sigstore charts are **MySQL-only**: Trillian's `--storage_system`/`--mysql_uri` arguments and Rekor's `--search_index.*` arguments only wire MySQL DSNs. The dedicated `mysql-sigstore` instance is therefore MySQL rather than the shared PostgreSQL used by Dependency-Track.
- Fulcio uses the `fileca` certificate authority: the chart's `createcerts` Job generates a short-lived CA and key on first deploy. KMS-backed signing (AWS/GCP) is out of scope.
- The `sigstore-mysql` Secret bridges the dedicated MySQL credentials into the key names the charts expect (`mysql-user`, `mysql-password`, `mysql-database`). It is created in **both** `rekor-system` and `trillian-system` because the Rekor server and the Trillian log server/signer each reference it via a namespace-scoped `secretKeyRef`.
- **`createcerts` is a regular Job (not a Helm hook) with `ttlSecondsAfterFinished: 3600`**, so it re-runs on every re-deploy and **regenerates the Fulcio CA**. The ctlog's trusted root (`ctlog-secret`) is only refreshed when the `fulcio-ctlog-createctconfig` Job runs, so after a CA rotation the CT log rejects new certificates ("Error entering certificate in CTL"). If signing starts failing after a re-deploy, re-run `createctconfig` and restart the ctlog Deployment (see Troubleshooting). A stable, pre-seeded CA (with `createcerts.enabled: false`) is the recommended fix for anything beyond throwaway dev.
- Fulcio's default config only trusts the issuer `https://kubernetes.default.svc` (and the `https://kubernetes.*.svc` meta-issuer). This cluster mints ServiceAccount tokens with issuer `https://kubernetes.default.svc.cluster.local`, so the dev overlay adds that issuer under `config.contents.OIDCIssuers`.
- All environments use the **Container Registry** (`github.com` for dev/stage, `github.com` for prod) instead of an in-cluster registry. It is a permanent, public-CA instance reachable from both the workstation (cosign, `docker`) and the cluster (image pulls via the `registry-pull` imagePullSecret). Each overlay records the host in a `registry-config` ConfigMap (namespace `sigstore-registry`).

### 3.2. 2.2 Instructions

```bash
make k8s-deploy K8S_ENV=dev
make k8s-destroy K8S_ENV=dev
```

### 3.3. 2.3 Usage

Keyless signing uses an **OIDC identity token** as the signing identity. Two providers are supported, selected by `SSCS_COSIGN_IDENTITY_PROVIDER` (default `kubernetes`):

| Provider     | Identity                                      | Token source                                 |
| ------------ | --------------------------------------------- | -------------------------------------------- |
| `kubernetes` | Kubernetes ServiceAccount `cosign-dev`        | `kubectl create token … --audience=sigstore` |
| `github`     | GitHub OAuth application (client_credentials) | `POST /oauth/token` (scope `openid`)         |

The Makefile wraps the whole flow (cosign 3.x, config-based):

```bash
# Build and push the image to the Container Registry
make container-docker-build CONTAINER_IMAGE=github.com/<group>/<project> CONTAINER_TAG=<tag>
make container-docker-push CONTAINER_IMAGE=github.com/<group>/<project> CONTAINER_TAG=<tag>

# Sign the image (default: Kubernetes SA identity)
make sscs-cosign-sign IMAGE=github.com/<group>/<project>:<tag>

# Sign with the GitHub OIDC identity (opt-in)
make sscs-cosign-sign IMAGE=github.com/<group>/<project>:<tag> SSCS_COSIGN_IDENTITY_PROVIDER=github

# Verify a signature against the self-hosted Rekor log, asserting the signing identity
make sscs-cosign-verify-image IMAGE=github.com/<group>/<project>:<tag>

# Attach a SLSA v1 provenance attestation (keyless, same identity as sign)
make sscs-cosign-attest-slsa IMAGE=github.com/<group>/<project>:<tag>

# Verify the SLSA provenance attestation (returns the verified in-toto statement)
make sscs-cosign-verify-attestation-slsa IMAGE=github.com/<group>/<project>:<tag>
```

Images are pushed to the Container Registry (`github.com` for dev/stage, `github.com` for prod). cosign authenticates to it with the `--registry-username`/`--registry-password` flags (defaulting to `GITHUB_REGISTRY_USER`/`GITHUB_REGISTRY_PASSWORD`, overridable via `SSCS_REGISTRY_USER`/`SSCS_REGISTRY_PASSWORD`).

#### 3.3.1. GitHub OIDC identity (opt-in)

> [!NOTE]
> In real GitHub CI, keyless signing jobs receive `SIGSTORE_ID_TOKEN` automatically through the template's `id_tokens` configuration. No OAuth client credentials are required by the CI job. `GITHUB_OIDC_CLIENT_ID` and `GITHUB_OIDC_CLIENT_SECRET` belong to the separate host-side `sscs-cosign-github-token` helper flow. `github-ci-local` cannot mint a GitHub CI `id_token`: local runs must provide `SIGSTORE_ID_TOKEN` explicitly, or let `make cicd-gcl-run-signing` mint one via OAuth client-credentials when those values are set. If minting fails, that target falls back to HSM-only unless a keyless-only `JOB=` was requested.

GitHub is a standard OIDC provider (issuer = the GitHub instance, **not** the container registry host). To use it as the signing identity:

1. **Create a GitHub OAuth application** (Admin → Applications, or a project/group application): confidential, `client_credentials` grant, no redirect URL needed.
2. **Set the credentials** in `.env`: `GITHUB_OIDC_CLIENT_ID`, `GITHUB_OIDC_CLIENT_SECRET`.
3. **Set the Fulcio issuer `ClientID`** to the same `client_id` in `overlays/<env>/values-fulcio.yaml` (the `https://github.com` entry, `Type: username` + `SubjectDomain`). Fulcio validates the token's `aud` against this `ClientID`.
4. **Re-deploy** so the new Fulcio config takes effect.
5. **Sign** with `SSCS_COSIGN_IDENTITY_PROVIDER=github`. The certificate identity is `<sub>!<SubjectDomain>` (the application's numeric `sub` claim).
6. **Verify** with `SSCS_COSIGN_IDENTITY_PROVIDER=github GITHUB_OIDC_IDENTITY=<numeric-sub>` (read the `sub` from a minted token: `make sscs-cosign-github-token` then decode the JWT).

#### 3.3.2. SLSA provenance attestation

Beyond the signature, cosign can attach a **SLSA provenance attestation** — a signed in-toto statement describing *how* the image was built (builder, build type, parameters). It is signed keylessly with the same identity as `sscs-cosign-sign` and stored alongside the signature in the registry.

```bash
# Generate a minimal SLSA v1 provenance predicate (local/dev) and attach it
make sscs-cosign-attest-slsa IMAGE=github.com/<group>/<project>:<tag>

# Verify it (prints the verified in-toto statement to cosign-verify-attestation-slsa.json)
make sscs-cosign-verify-attestation-slsa IMAGE=github.com/<group>/<project>:<tag>
```

Key points:

- **Predicate type** — `SSCS_SLSA_TYPE` (default `slsaprovenance1` = SLSA v1, `https://slsa.dev/provenance/v1`). `slsaprovenance` = SLSA v0.2.
- **The `--predicate` file must contain the provenance *predicate object* only** (e.g. `buildDefinition` + `runDetails` for v1) — **not** a full in-toto statement. cosign builds the statement itself (subject from the image ref, `predicateType` from the type). Passing a full statement results in an empty `predicate: {}`.
- **`sscs-cosign-slsa-provenance`** generates a structurally valid minimal predicate for local/dev use (resolves the image digest, records the builder identity + a build type). If `SSCS_SLSA_PREDICATE` already exists it is used as-is.
- **Credible provenance comes from the real builder.** For production, generate the provenance *inside the build system* (e.g. GitHub CI attestation, which knows the actual pipeline, commit, and materials) and pass it via `SSCS_SLSA_PREDICATE=<file>` to `sscs-cosign-attest-slsa`. The local generator is a placeholder so the flow is testable end-to-end.
- **Verification** asserts the attestation's signature (Fulcio cert + Rekor inclusion) and the signing identity, then returns the statement. `--type` filters which attestations are returned.

What the targets do under the hood:

1. `sscs-cosign-trust-bundle` — concatenates the self-signed `fulcio.localhost` + `rekor.localhost` ingress certs into `logs/sscs/sigstore-ingress-ca.pem` (passed to cosign via `SSL_CERT_FILE`). The registry uses a public CA, so no registry cert is added.
2. `sscs-cosign-signing-config` — `cosign signing-config create` pointing at the self-hosted Fulcio/Rekor endpoints and the active OIDC issuer (cosign 3.x `sign` no longer accepts `--fulcio-url`/`--rekor-url`).
3. `sscs-cosign-trusted-root` — builds a Sigstore TrustedRoot JSON bundling the Fulcio CA, the Rekor public key, and the CT-log (ctlog) public key.
4. `sscs-cosign-sign` — mints the identity token (Kubernetes SA token with `--audience=sigstore`, or a GitHub `client_credentials` token via `sscs-cosign-github-token`) and runs `cosign sign --signing-config … --trusted-root … --identity-token …` (with registry credentials).
5. `sscs-cosign-verify-image` — `cosign verify --trusted-root … --certificate-identity <identity> --certificate-oidc-issuer <issuer> …` (with registry credentials). For `kubernetes`: identity `https://kubernetes.io/namespaces/fulcio-system/serviceaccounts/cosign-dev`, issuer `https://kubernetes.default.svc.cluster.local`. For `github`: identity `<sub>!<github-domain>`, issuer `https://github.com`.
6. `sscs-cosign-slsa-provenance` — writes the SLSA provenance predicate object to `SSCS_SLSA_PREDICATE` (resolving the image digest).
7. `sscs-cosign-attest-slsa` — mints the identity token and runs `cosign attest --type <type> --predicate <file> --signing-config … --trusted-root … --identity-token …` (with registry credentials).
8. `sscs-cosign-verify-attestation-slsa` — `cosign verify-attestation --type <type> --trusted-root … --certificate-identity <identity> --certificate-oidc-issuer <issuer> …` (with registry credentials).

All cosign output is written to `logs/sscs/` (not printed to the terminal):

| Target                                | Output file(s)                                                                                            |
| ------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `sscs-cosign-sign`                    | `cosign-sign.log` (stdout + stderr)                                                                       |
| `sscs-cosign-verify-image`            | `cosign-verify-image.json` (verified-signatures JSON) + `cosign-verify-image.log` (stderr)                |
| `sscs-cosign-attest-slsa`             | `cosign-attest-slsa.log` (stdout + stderr)                                                                |
| `sscs-cosign-verify-attestation-slsa` | `cosign-verify-attestation-slsa.json` (verified in-toto statement) + `cosign-verify-attestation-slsa.log` |
| `sscs-cosign-token`                   | `cosign-token.log` (sensitive — the token is never printed)                                               |

> The signing identity is the ServiceAccount, not a person: any workload that can mint a token for `cosign-dev` can sign as it. For CI, prefer an in-cluster Job with a projected, audience-restricted token (`audience: sigstore`) rather than manually minted tokens.

### 3.4. 2.4 Signing & Verification Flows

**Introduction**

Both approaches are applied to the same artifact digest, so the registry holds two independent signatures: the keyless (certificate-based) signature and the HSM (raw) signature. The keyless signature establishes who signed and when (identity and Rekor/CT anchoring, verified through a networked trust infrastructure), while the HSM signature establishes that the artifact was signed by the designated release authority and that its integrity has been preserved (verified offline against a pinned public key).

> [!NOTE]
> A verifier (admission controller, release gate, or device) enforces a policy-level AND: accept the artifact only if **both** checks pass. The two signatures are cryptographically independent — the binding is the verification policy, not a composite signature.

**Keyless OIDC Signing**

The CI runner (cosign) authenticates to an OIDC provider (GitHub) to request a short-lived identity token, which it exchanges with Fulcio for an ephemeral signing certificate bound to that identity. cosign generates a one-time keypair, signs the artifact, and uploads the signature + certificate to the Rekor transparency log before pushing the signature bundle to the registry. Verification is networked and trust-anchored, it validates the certificate chain against the Fulcio CA, asserts the signing identity and issuer, and confirms inclusion in Rekor and the CT (Certificate Transparency) log without long-lived keys.

**Key-Based Signing with HSM (PKCS#11)**

A keypair is generated once inside an HSM (SoftHSM), and only the public key leaves the HSM. The runner signs the artifact by invoking the HSM over PKCS#11, the private key never leaves the hardware, and bundles the raw signature with the artifact and public key for distribution. A constrained device (e.g. a bootloader) verifies the signature against the pinned public key entirely offline.

```mermaid
sequenceDiagram
    autonumber
    actor Runner as CI Runner (cosign)
    participant OIDC as OIDC Provider (GitHub)
    participant Fulcio as Fulcio (CA)
    participant CTLog as Trillian (CT)
    participant HSM as HSM (SoftHSM)
    participant Rekor as Rekor (Transparency Log)
    participant Reg as Registry (GitHub)
    actor Device as Device (Bootloader)

    rect rgb(235, 248, 245)
        Note over Runner,Reg: Keyless OIDC Signing
        Runner->>Runner: Build artifact + hash
        Runner->>OIDC: Request identity token
        OIDC-->>Runner: Identity token (JWT)
        Runner->>Fulcio: CreateSigningCert(identity token)
        Fulcio->>OIDC: Validate token (JWKS)
        Fulcio->>Fulcio: Sign cert with CA key
        Fulcio->>CTLog: Add signing cert to CT log
        CTLog-->>Fulcio: CT (timestamped inclusion)
        Fulcio-->>Runner: Short-lived signing cert
        Runner->>Runner: Generate ephemeral keypair /<br>sign artifact (DSSE)
        Runner->>Rekor: Upload signature + cert
        Rekor-->>Runner: Log entry + inclusion proof
        Runner->>Reg: Push artifact +<br>signature bundle
    end

    rect rgb(242, 245, 255)
        Note over Runner,Device: Key-Based Signing with HSM (PKCS11)
        Runner->>HSM: Generate keypair (PKCS11)
        HSM-->>Runner: Public key (only exportable part)
        Runner->>HSM: Sign artifact via PKCS11 (private key never leaves HSM)
        HSM-->>Runner: Signature
        Runner->>Runner: Bundle signature + hash
        Runner->>Reg: Push artifact +<br>signature bundle + public key
        Device->>Reg: Pull artifact +<br>signature bundle + public key
        Device->>Device: Verify signature & integrity /<br>pinned public key /<br>(offline: no CA / log / identity)
    end
```

Notes on the keyless flow (as implemented):

- The **ephemeral keypair is generated by cosign (the runner)**, not by Fulcio — Fulcio only signs the short-lived certificate with the CA key.
- **Identity token** — minted per provider (`SSCS_COSIGN_IDENTITY_PROVIDER`): `kubernetes` → `kubectl create token cosign-dev -n fulcio-system --audience=sigstore`; `github` → `POST /oauth/token` (`client_credentials`, scope `openid`).
- **Fulcio validates the OIDC token itself** (fetching the issuer's JWKS — which is why the cluster needs the `fulcio-oidc-anonymous` RBAC for anonymous JWKS access); the token travels Runner → Fulcio.
- **CA backend is `fileca`**: the CA key lives in the `fulcio-server-secret` Secret, generated by the chart's `createcerts` Job. The Job re-runs on every re-deploy and **rotates the CA** (see Troubleshooting). The planned **HSM-backed CA** (`pkcs11ca` + SoftHSM, `--variant hsm`) moves the CA root key into the HSM token (PKCS#11, non-exportable) — the root then stays stable across re-deploys, and the `Fulcio → Fulcio: sign cert` step becomes `Fulcio → HSM: sign cert via PKCS#11`.
- **Fulcio embeds an SCT** from the CT log (ctlog, Trillian-backed) into every signing certificate — this is the certificate-transparency anchor, independent of Rekor.
- **Rekor** logs the signature + certificate and returns an inclusion proof that cosign embeds in the bundle; the bundle is pushed to the registry under the `sha256-<digest>` tag (the GitHub registry has no OCI referrers API).
- **Verification** can be performed by a different party at a different time: DSSE signature against the cert's ephemeral key, certificate chain against the Fulcio CA (trusted root) + identity/issuer assertion, offline Rekor inclusion check, and the embedded SCT against the CT log.

Notes on the key-based flow:

- The **GitHub Registry is the single distribution point** for both models — it is the simplified, unified collection of all supported GitHub registry types (Container, Package, and generic artifact registries). The keyless flow stores the OCI image + signature bundle; the key-based flow stores the firmware BIN + its signature bundle + the pinned public key.
- The **public key is generated once** (one-time ceremony in the HSM) and **distributed with the artifact** — the device pulls BIN + signature + public key together and pins the key on first use. Only the public half ever leaves the HSM; the private key never does.
- Device verification is **offline** in the cryptographic sense: it needs only the BIN, the signature bundle, and the pinned public key — no CA chain, no transparency log, no identity provider. (The initial pull from the registry is a plain artifact download, not a trust operation.)

**Key-based HSM flow — usage (Makefile)**

The key-based flow is implemented as a set of `sscs-hsm-*` / `sscs-cosign-*-blob-hsm` targets. It is **fully offline** (no Fulcio/Rekor, no network) and uses a **custom cosign image** built with the `pkcs11key` tag plus SoftHSM2 (`container/softhsm/Dockerfile`) — the official `ghcr.io/sigstore/cosign` image is distroless and not built with that tag.

```bash
# 0. One-time: build the cosign+SoftHSM image
make sscs-hsm-image

# 1. Initialise the SoftHSM token + generate the release key pair (idempotent).
#    Requires SSCS_HSM_PIN (set in the environment or .env — never hardcode it).
make sscs-hsm-setup

# 2. Introspect (optional)
make sscs-hsm-list-tokens
make sscs-hsm-list-keys

# 3. Export the PUBLIC key (distributed with the artifact for offline verification)
make sscs-hsm-public-key            # -> logs/sscs/hsm-public-key.pub

# 4. Sign a firmware blob with the HSM key (PKCS#11, offline)
make sscs-cosign-sign-blob-hsm BLOB=firmware.bin   # -> logs/sscs/firmware.bin.sigbundle

# 5. Verify the blob against the pinned public key (offline)
make sscs-cosign-verify-blob-hsm BLOB=firmware.bin

# 6. Combined (policy-level AND): keyless image verify + HSM blob verify
make sscs-cosign-verify-combined IMAGE=<image_ref> BLOB=firmware.bin
```

Notes:

- **SoftHSM is a testing stand-in for a real HSM.** The "token" is a file on disk under `.local/sscs/softhsm/tokens/` (gitignored). The PKCS#11 interface is identical to a hardware HSM — for production, point `SSCS_HSM_MODULE` at a real PKCS#11 module and the same cosign flow works unchanged.
- **The private key never leaves the token** (it is created non-exportable: `CKA_PRIVATE` + `CKA_SENSITIVE`). Only the public key is exported.
- **The PIN is passed via `COSIGN_PKCS11_PIN`** (cosign's documented mechanism) and is read from `SSCS_HSM_PIN` (environment / `.env`). It is never written to a log.
- **Offline flags (cosign v3.1.4):** signing uses `--use-signing-config=false --tlog-upload=false` (v3.1.4 has no `--no-signing-config` flag — `--use-signing-config` is the deprecated equivalent), so no TUF/Sigstore services and no Rekor upload. Verification uses `--insecure-ignore-tlog` because the bundle carries no tlog entries — the trust anchor is the **pinned public key**, not a transparency log. The keyless side stays pure with `--signing-config`; the two are bound only by the verification policy (`sscs-cosign-verify-combined`), not by a composite signature.

**Key-based HSM flow — in-cluster (Kubernetes)**

The same key-based flow can run **inside the cluster** instead of on the host. The signer is a pure-Kustomize service at `infrastructure/services/hsm/` (namespace `hsm-system`): the render holds only the persistent infrastructure (namespace, `hsm-signer` ServiceAccount, and the `hsm-token` PVC that stores the SoftHSM token). The one-time **ceremony Job** and the per-artifact **signing Job** are ephemeral and Makefile-driven (templates in `infrastructure/services/hsm/templates/`), not part of the render. The keyless stack is untouched; the two flows are bound only by `sscs-cosign-verify-combined`.

```bash
# 0. One-time: build + push the cosign+SoftHSM image to the GitHub registry
make sscs-hsm-image-push

# 1. Deploy the in-cluster infra (namespace, SA, PVC) + provision Secrets
#    (copies registry-pull into hsm-system, creates hsm-pin from .env)
make sscs-hsm-cluster-deploy

# 2. One-time key ceremony in-cluster (idempotent): init token + keypair on the
#    PVC, export the public key to the hsm-public-key Secret + logs/sscs/
make sscs-hsm-cluster-ceremony

# 3. Sign a firmware blob in-cluster (PKCS#11, offline) -> logs/sscs/<blob>.sigbundle
make sscs-hsm-cluster-sign BLOB=firmware.bin

# 4. Verify (host-side, offline) — same targets as the host flow
make sscs-hsm-cluster-verify BLOB=firmware.bin
make sscs-cosign-verify-combined IMAGE=<image_ref> BLOB=firmware.bin
```

Notes:

- **The in-cluster token lives on a PVC** (`hsm-token`, `ReadWriteOnce`), not a host bind-mount. It is a **testing stand-in** — the token file is only as strong as the PVC's encryption at rest. A production HSM would be a network PKCS#11 endpoint (no local token file); the cosign flow is unchanged.
- **The PIN is read from `.env` (`SSCS_HSM_PIN`)** and written to the `hsm-pin` Secret by `sscs-hsm-cluster-deploy`. The in-cluster token is on a fresh PVC, so its PIN is independent of the host token dir.
- **The `registry-pull` imagePullSecret** must exist in `sigstore-registry` (the source); `sscs-hsm-cluster-deploy` copies it into `hsm-system` (imagePullSecrets must live in the pod's namespace).
- **Verification stays host-side/offline** — the bundle is copied back to `logs/sscs/` and verified against the pinned public key, exactly as in the host flow.

## 4. Stage and production secrets

Stage and production expect the following Secrets to be supplied externally:

| Namespace           | Secret                | Required keys                                    | Consumer                   |
| ------------------- | --------------------- | ------------------------------------------------ | -------------------------- |
| `mysql-sigstore`    | `mysql-sigstore-auth` | `mysql-root-password`, `mysql-password`          | MySQL                      |
| `rekor-system`      | `sigstore-mysql`      | `mysql-user`, `mysql-password`, `mysql-database` | Rekor search index         |
| `trillian-system`   | `sigstore-mysql`      | `mysql-user`, `mysql-password`, `mysql-database` | Trillian log server/signer |
| `fulcio-system`     | `fulcio-tls`          | `tls.crt`, `tls.key`                             | Fulcio ingress TLS         |
| `rekor-system`      | `rekor-tls`           | `tls.crt`, `tls.key`                             | Rekor ingress TLS          |
| `sigstore-registry` | `registry-pull`       | `.dockerconfigjson`                              | External registry pulls    |

> [!NOTE]
> The `registry-pull` imagePullSecret is required in **all** environments (dev, stage, and production) — every overlay references it via the `registry-config` ConfigMap's `authSecret` key. Create it from a `docker login` to the environment's registry host.

### 4.1. Certificates and Public Keys

### Public Keys

Distributed alongside artifacts for offline verification, used to verify the authenticity of artifacts signed with the corresponding private keys.

- HSM Public Key
  > The HSM release public key from `hsm-public-key.pub` (a 256-bit P-256 ECDSA key, decoded via `openssl pkey -pubin -text`).

  ```text
  Public-Key: (256 bit)
  pub:
      04:6d:c3:2d:88:f2:49:a2:5e:c0:97:f5:12:d0:b3:
      ec:9c:93:1c:b9:5c:6d:99:5d:da:b1:49:70:0c:7a:
      ae:be:36:af:88:80:10:f7:ac:01:fc:1c:e0:e7:b0:
      f9:cd:48:4f:12:78:29:ea:78:06:bb:a8:0a:50:33:
      e3:81:eb:fa:aa
  ASN1 OID: prime256v1
  NIST CURVE: P-256
  ```

1. Key Features

    - Ephemeral, Non-exportable Key Pair
      > The key pair is generated once inside the HSM (SoftHSM) and the private key is created non-exportable (`CKA_PRIVATE` + `CKA_SENSITIVE`). Only the public half ever leaves the HSM, so the release authority's signing key can never be exfiltrated.

    - Offline Verification Anchor
      > The public key is distributed alongside the artifact and pinned by the verifier on first use. Verification is fully offline — it needs only the artifact, the signature bundle, and this key, with no CA chain, transparency log, or identity provider.

    - P-256 (prime256v1) ECDSA
      > A 256-bit NIST P-256 elliptic-curve key, the standard curve for ECDSA signatures. It provides a strong security margin with compact keys and signatures, well suited to constrained devices (e.g. bootloaders) that verify the signature.

### Keyless Certificates

Issued by Fulcio for signing artifacts without a local key. These certificates are validated by the ctlog using the Fulcio root CA.

- Keyless Certificate
  > The Fulcio-issued signing certificate extracted from `firmware.bin.keyless.sigbundle` (verificationMaterial.certificate.rawBytes), decoded via `openssl x509 -text`. It shows the `cosign-dev` ServiceAccount identity, the `https://kubernetes.default.svc.cluster.local` issuer, the 10-minute validity window, and the embedded CT Precertificate SCT.

  ```text
  Certificate:
      Data:
          Version: 3 (0x2)
          Serial Number:
              15:9d:3e:1c:e5:69:d8:93:c5:c3:0f:97:ae:6e:b1:ab:a7:5d:b1:e4
          Signature Algorithm: ecdsa-with-SHA256
          Issuer: C = USA, ST = California, L = San Francisco, street = 548 Market St, postalCode = 57274, O = Linux Foundation
          Validity
              Not Before: Dec  3 07:03:04 2026 GMT
              Not After : Dec  3 07:13:04 2026 GMT
          Subject: 
          Subject Public Key Info:
              Public Key Algorithm: id-ecPublicKey
                  Public-Key: (256 bit)
                  pub:
                      04:f7:5c:72:f5:25:54:05:15:b3:e0:dd:6c:e5:75:
                      89:ed:83:51:eb:b3:aa:05:e5:d2:f7:33:ca:1d:a3:
                      0f:6b:fb:de:3c:b9:be:d5:4d:89:7b:8c:fd:4c:d1:
                      66:5e:be:3d:9c:c0:80:1d:a3:19:2f:22:c8:88:4a:
                      de:d0:a6:e2:74
                  ASN1 OID: prime256v1
                  NIST CURVE: P-256
          X509v3 extensions:
              X509v3 Key Usage: critical
                  Digital Signature
              X509v3 Extended Key Usage: 
                  Code Signing
              X509v3 Authority Key Identifier: 
                  36:5C:40:06:6B:55:0A:2F:A6:CE:96:80:CB:CD:3D:E3:DF:AE:14:23
              X509v3 Subject Alternative Name: critical
                  URI:https://kubernetes.io/namespaces/fulcio-system/serviceaccounts/cosign-dev
              1.3.6.1.4.1.57264.1.1: 
                  https://kubernetes.default.svc.cluster.local
              1.3.6.1.4.1.57264.1.8: 
                  .,https://kubernetes.default.svc.cluster.local
              1.3.6.1.4.1.57264.1.24: 
                  ..system:serviceaccount:fulcio-system:cosign-dev
              CT Precertificate SCTs: 
                  Signed Certificate Timestamp:
                      Version   : v1 (0x0)
                      Log ID    : 9A:CF:F9:13:8D:6E:70:15:08:03:2F:96:40:3D:30:A6:
                                  CE:A1:0E:2C:A5:C0:4B:C8:39:1D:50:0E:1D:72:E3:2C
                      Timestamp : Dec  3 07:03:04.120 2026 GMT
                      Extensions: none
                      Signature : ecdsa-with-SHA256
                                  30:46:02:21:00:92:B7:BB:6E:42:6D:94:C6:89:79:FB:
                                  07:A1:E1:96:07:25:BF:2C:00:4F:64:30:18:14:26:10:
                                  A6:D9:62:63:4F:02:21:00:A0:A4:62:65:45:1F:B0:91:
                                  8A:67:BF:09:44:4D:56:C6:D3:D5:35:EF:C2:3B:CA:68:
                                  BA:47:65:5B:31:AF:9E:C2
      Signature Algorithm: ecdsa-with-SHA256
      Signature Value:
          30:45:02:21:00:d8:fc:fc:a7:5b:30:94:ed:be:9f:07:3e:49:
          ca:8a:cc:63:38:c9:4e:04:04:a3:0b:7e:7d:09:60:15:ea:bd:
          68:02:20:48:1e:e2:85:f6:a6:d6:18:75:ed:88:70:16:66:42:
          cc:77:cc:8d:1b:6e:74:3d:e2:64:02:6f:72:c9:15:12:68
  ```

1. Key Features

    - OIDC Identity Binding
      > The certificate's Subject Alternative Name pins the signing identity (`https://kubernetes.io/namespaces/fulcio-system/serviceaccounts/cosign-dev`) and the custom Sigstore extensions record the OIDC issuer (`https://kubernetes.default.svc.cluster.local`). Verification can therefore assert *who* signed, not just that a valid signature exists.

    - Digital Signature
      > The CA's signature is computed over the whole TBSCertificate (`Data:` block), which includes the extensions, the SAN (`.../serviceaccounts/cosign-dev`), the OIDC issuer extensions, and the embedded SCT. A verifier that validates the signature is therefore simultaneously confirming that the identity, issuer, and CT-log anchor are all authentic and unmodified.

    - Short-lived (10-minute) Validity
      > Issued by Fulcio with a 10-minute validity window (`Not Before` → `Not After`). The ephemeral key pair is single-use, so a compromised or leaked certificate is useless after it expires — there are no long-lived keys to protect.

    - Certificate Transparency Anchor (Embedded SCT)
      > Fulcio embeds a Signed Certificate Timestamp (SCT) from the ctlog (Trillian-backed CT log) into every signing certificate. This provides an independent, tamper-evident proof that the certificate was publicly logged, separate from Rekor.

## 5. Troubleshooting

```bash
kubectl --kubeconfig=.local/kubeconfig/dev.yaml get pods -A
kubectl --kubeconfig=.local/kubeconfig/dev.yaml get pods -n fulcio-system -n rekor-system -n trillian-system -n ctlog-system -n mysql-sigstore

# Fulcio health
curl -k https://fulcio.localhost/api/v2/ctfe

# Rekor log info
curl -k https://rekor.localhost/api/v1/log

# Registry catalog (GitHub basic auth)
curl -k -u <github-user>:<github-token> https://github.com/v2/_catalog
```

Watch the one-shot Jobs to completion: `createcerts` (Fulcio CA), `createtree` (Rekor + ctlog logs), and `createdb` (Trillian schema).

**cosign can't reach the registry** — the registry is a public GitHub hostname (`github.com` / `github.com`), so no local proxy mapping or self-signed cert is needed. Ensure the workstation can resolve the hostname and that `GITHUB_REGISTRY_USER`/`GITHUB_REGISTRY_PASSWORD` (or `SSCS_REGISTRY_USER`/`SSCS_REGISTRY_PASSWORD`) are set. If you change the credentials, update the `registry-pull` imagePullSecret together.

**Signing fails with "Error entering certificate in CTL" after a re-deploy** — the `createcerts` Job rotated the Fulcio CA but the ctlog still trusts the old root. Resync the CT log:

```bash
kubectl --kubeconfig=.local/kubeconfig/dev.yaml delete job fulcio-ctlog-createctconfig -n ctlog-system
echo "yes-dev" | make k8s-deploy K8S_ENV=dev   # re-creates the createctconfig Job
kubectl --kubeconfig=.local/kubeconfig/dev.yaml rollout restart deployment/ctlog -n ctlog-system
```

Confirm the ctlog now trusts the current CA (fingerprints should match):

```bash
kubectl get secret ctlog-secret -n ctlog-system -o jsonpath='{.data.fulcio-1}' | base64 -d | openssl x509 -noout -fingerprint -sha256
kubectl get secret fulcio-server-secret -n fulcio-system -o jsonpath='{.data.cert}' | base64 -d | openssl x509 -noout -fingerprint -sha256
```

### 5.1. CTLog resync for Keyless Signing

- Error Message
  > A **misleading** client-side error from cosign. It is *not* an HTTP/2 or Rekor problem and the request never reaches Rekor. The real failure is upstream at Fulcio: `CreateSigningCertificate` returns `400 Error entering certificate in CTL` because the ctlog rejects the new signing certificate.

  ```text
  Error: signing firmware.bin: signing bundle: error signing bundle: http2: response body closed
  ```

- Root Cause
  > The ctlog loads its trusted-root pool from `ctlog-secret` **only at startup** and does not hot-reload. A running ctlog that predates the current Fulcio root therefore rejects every new signing certificate.

  Confirm the two correlated errors:

  ```bash
  # Fulcio: "Error entering certificate in CTL"
  kubectl --kubeconfig=.local/kubeconfig/dev.yaml logs -n fulcio-system deploy/fulcio-server --tail=50 | grep -i 'CTL\|certificate'
  # ctlog: "certificate signed by unknown authority"
  kubectl --kubeconfig=.local/kubeconfig/dev.yaml logs -n ctlog-system deploy/ctlog --tail=50 | grep -i 'unknown authority\|AddPreChain'
  ```

  Then check whether the live Fulcio root is already present in the ctlog's trusted roots (its fingerprint should match one of the `fulcio-N` keys):

  ```bash
  curl -k https://fulcio.localhost/api/v1/rootCert | openssl x509 -noout -fingerprint -sha256
  for k in fulcio-0 fulcio-1 fulcio-2 fulcio-3; do
    kubectl get secret ctlog-secret -n ctlog-system -o jsonpath="{.data.$k}" | base64 -d | openssl x509 -noout -fingerprint -sha256
  done
  ```

- Action
  > If the live root **is** in the secret, the running ctlog just needs to reload it. If the live root is **not** in the secret, run the full resync from the "Error entering certificate in CTL" entry above, then restart the ctlog.
  > This ensures that the ctlog trusts the current Fulcio root and can successfully log new signing certificates.

  ```bash
  kubectl --kubeconfig=.local/kubeconfig/dev.yaml rollout restart deployment/ctlog -n ctlog-system
  ```

### 5.2. Prevent CA rotation with a pre-seeded CA

The resync in [5.1](#51-ctlog-resync-for-keyless-signing) is a **workaround** — it papers over the root cause, which is that the chart's `createcerts` Job is a regular Job (not a Helm hook) with `ttlSecondsAfterFinished: 3600`, so it **re-runs on every re-deploy and regenerates the Fulcio CA**. Any redeploy (a chart version bump, a values change, a `k8s-deploy`) therefore rotates the root, and a ctlog that was not rolled at the same time is left trusting the old root.

The proper fix for anything beyond throwaway dev is a **stable, pre-seeded CA**: generate the CA once, store it in the `fulcio-server-secret` Secret, and disable the `createcerts` Job so the root never rotates.

> [!NOTE]
> The `fileca` backend reads the CA from the `fulcio-server-secret` Secret (keys `cert`, `private`, `password` — the deployment mounts `private` → `key.pem`, `cert` → `cert.pem`, and reads `password` as the key passphrase). Pre-seeding that Secret and setting `createcerts.enabled: false` makes the CA survive re-deploys.

**1. Generate a CA once** (outside the cluster) and store it in the Secret:

```bash
# Generate a CA key + self-signed root certificate
openssl genrsa -out fulcio-ca.key 2048
openssl req -x509 -new -key fulcio-ca.key -sha256 -days 3650 \
  -subj "/O=Linux Foundation/CN=fulcio-ca" -out fulcio-ca.crt

# Store it in the Secret the fileca backend expects (namespace fulcio-system)
kubectl --kubeconfig=.local/kubeconfig/dev.yaml create secret generic fulcio-server-secret \
  -n fulcio-system \
  --from-file=cert=fulcio-ca.crt \
  --from-file=private=fulcio-ca.key \
  --from-literal=password="" \
  --dry-run=client -o yaml | kubectl --kubeconfig=.local/kubeconfig/dev.yaml apply -f -
```

**2. Disable the `createcerts` Job** in the environment's Fulcio values (e.g. `overlays/dev/values-fulcio.yaml`):

```yaml
createcerts:
  enabled: false
```

**3. Re-deploy and resync the ctlog once** so it trusts the new, now-stable root:

```bash
echo "yes-dev" | make k8s-deploy K8S_ENV=dev
kubectl --kubeconfig=.local/kubeconfig/dev.yaml rollout restart deployment/ctlog -n ctlog-system
```

After this, re-deploys no longer rotate the CA, so the [5.1](#51-ctlog-resync-for-keyless-signing) resync is no longer needed. (The planned HSM-backed CA — `pkcs11ca` + SoftHSM — achieves the same stability by keeping the root key in a non-exportable HSM token.)
