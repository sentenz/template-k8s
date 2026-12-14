# SSCS HSM (PKCS#11) Key-Based Signing

In-cluster HSM (PKCS#11) key-based signing for firmware artifacts. This is the **in-cluster counterpart** of the host-based `sscs-hsm-*` flow documented in [`../sigstore/README.md`](../sigstore/README.md) §2.4. The signer runs the same cosign+SoftHSM image inside the cluster against a SoftHSM token on a PVC, driven by ephemeral Jobs. The keyless OIDC stack (Fulcio/Rekor/ctlog/Trillian) is untouched; the two flows are bound only by the verification policy (`sscs-cosign-verify-combined`).

- [1. Components](#1-components)
- [2. Layout](#2-layout)
- [3. Usage](#3-usage)
- [4. Notes](#4-notes)

## 1. Components

| Resource          | Kind  | Name              | Role                                                                                   |
| ----------------- | ----- | ----------------- | -------------------------------------------------------------------------------------- |
| Namespace         | `v1`  | `hsm-system`      | Holds the signer workload and its Secrets.                                             |
| ServiceAccount    | `v1`  | `hsm-signer`      | Used by the ceremony/signing Jobs. `imagePullSecrets: [registry-pull]`.                |
| Token PVC         | `v1`  | `hsm-token`       | `ReadWriteOnce`, 1Gi. Stores the SoftHSM token (and its non-exportable private key).   |
| PIN Secret        | `v1`  | `hsm-pin`         | `pin` key. Created by `sscs-hsm-cluster-deploy` from `.env` (`SSCS_HSM_PIN`).          |
| Public key Secret | `v1`  | `hsm-public-key`  | `public-key` key. Created by `sscs-hsm-cluster-ceremony` from the Job logs.            |
| Registry Secret   | `v1`  | `hsm-registry`    | `username`/`password` for the GitHub generic package registry (blob/bundle I/O).       |
| imagePullSecret   | `v1`  | `registry-pull`   | Copied into `hsm-system` by `sscs-hsm-cluster-deploy` (from `sigstore-registry`).      |
| Ceremony Job      | `Job` | `hsm-ceremony`    | One-time, idempotent: init token + keypair, export public key. Makefile-driven.        |
| Signing Job       | `Job` | `hsm-sign-<name>` | Per-artifact: fetch blob, sign via PKCS#11, push bundle. Makefile-driven, ephemeral.   |
| E2E test Job      | `Job` | `hsm-e2e`         | Self-contained sign → verify → tamper → verify control (no registry). Makefile-driven. |

```plaintext
   make (sscs-hsm-cluster-*)
   │
   ├── ceremony Job ──init token + keypair──▶ PVC (hsm-token)
   │                     ├──export public key──▶ hsm-public-key Secret + logs/sscs/
   │                     └──(best-effort) push public key──▶ package registry
   │
   ├── signing Job ──fetch blob (registry)──▶ cosign sign-blob (PKCS#11)──▶ push bundle (registry)
   │                     └──re-publish public key (same key)──▶ package registry (per-version)
   │
   └── e2e Job ──create blob──▶ sign (PKCS#11)──▶ verify (PASS)──▶ tamper──▶ verify (FAIL)
```

## 2. Layout

```plaintext
infrastructure/services/hsm/
├── base/
│   ├── kustomization.yaml      # resources: namespace, serviceaccount
│   ├── namespace.yaml          # hsm-system
│   └── serviceaccount.yaml     # hsm-signer (imagePullSecrets: registry-pull)
├── overlays/
│   ├── dev/
│   │   ├── kustomization.yaml  # resources: base, pvc
│   │   └── pvc.yaml            # hsm-token (RWO, 1Gi)
│   ├── stage/                  # same shape (structural stub)
│   └── prod/                   # same shape (structural stub)
└── templates/
    ├── ceremony-job.yaml       # __PLACEHOLDER__ tokens, sed-substituted by the Makefile
    ├── signing-job.yaml        # __PLACEHOLDER__ tokens (incl. __BLOB__), sed-substituted
    └── e2e-test-job.yaml       # self-contained sign/verify/tamper control (no registry)
```

The **render** (via `clusters/<env>/configs/kustomization.yaml`) holds only the persistent infrastructure: namespace, ServiceAccount, and PVC. The ceremony and signing Jobs are **not** part of the render — they are ephemeral, per-artifact, and Makefile-driven (kept out of the render to avoid a failed-Job-on-deploy footgun and Job-spec immutability issues).

## 3. Usage

1. Task

    ```bash
    # 0. One-time: build + push the cosign+SoftHSM image to the GitHub registry
    make sscs-hsm-image-push

    # 1. Deploy the in-cluster infra (namespace, SA, PVC) + provision Secrets
    #    (copies registry-pull into hsm-system, creates hsm-pin from .env,
    #     creates hsm-registry from SSCS_HSM_REGISTRY_USER/PASSWORD)
    make sscs-hsm-cluster-deploy

    # 2. One-time key ceremony in-cluster (idempotent): init token + keypair on the
    #    PVC, export the public key to the hsm-public-key Secret + logs/sscs/, and
    #    (best-effort) push the public key to the package registry
    make sscs-hsm-cluster-ceremony

    # 3. Upload a firmware blob to the package registry (needs a PAT, see §4)
    make sscs-hsm-registry-upload BLOB=firmware.bin

    # 4. Sign in-cluster (self-contained): the Job fetches the blob from the
    #    registry, signs via PKCS#11, pushes the bundle back, and the Makefile
    #    downloads it to logs/sscs/<blob>.sigbundle
    make sscs-hsm-cluster-sign BLOB=firmware.bin

    # 5. Verify (host-side, offline) — downloads blob+bundle, delegates to the host flow
    make sscs-hsm-cluster-verify BLOB=firmware.bin
    make sscs-cosign-verify-combined IMAGE=<image_ref> BLOB=firmware.bin

    # 5b. Verify a KEYLESS (OIDC) blob signature (mirrors sscs-cosign-verify-image,
    #     but for a blob + sigbundle). Local mode: BLOB is a local file, the bundle
    #     defaults to logs/sscs/<blob>.keyless.sigbundle (override with BUNDLE=).
    make sscs-cosign-verify-blob BLOB=firmware.bin
    # Remote mode: BLOB is the FILENAME in the package registry; the blob +
    # <blob>.keyless.sigbundle are downloaded to logs/sscs/ first, then verified.
    # (Requires a full run first so the registry blob matches the keyless bundle.)
    make sscs-cosign-verify-blob BLOB=firmware.bin REMOTE=1

    # 6. Self-contained in-cluster E2E control (NO registry): sign -> verify (PASS)
    #    -> tamper -> verify (FAIL). Proves the signing path without a PAT.
    make sscs-hsm-cluster-e2e
    ```

2. CI/CD (Local)

    Simulate the GitHub CI signing pipeline locally with `github-ci-local`. This
    runs the same jobs the real pipeline runs (`test-blob`, `hsm-sign`,
    `hsm-verify`, `keyless-sign`, `keyless-verify`) against the local kind
    cluster and self-hosted Sigstore stack, so the HSM and keyless flows can be
    exercised end-to-end without pushing to GitHub. Both signatures are published
    to the GitHub generic package registry
    (`.../packages/generic/firmware/<FIRMWARE_VERSION>/`, default `1.0.0`), so
    they can be inspected there or re-verified locally with the `*-verify` jobs
    below. The version is set with `FIRMWARE_VERSION` (see §3).

    ```bash
    # Full local signing run (HSM + keyless). Auto-mints a Kubernetes SA identity
    # token for the keyless jobs (github-ci-local cannot issue GitHub CI id_tokens).
    make cicd-gcl-run-signing CICD_GCL_ARGS=--needs

    # HSM-only local run (keyless jobs are skipped).
    make cicd-gcl-run-signing JOB=hsm-sign CICD_GCL_ARGS=--needs

    # Keyless-only local run. Omit SIGSTORE_ID_TOKEN to auto-mint a fresh SA
    # token, or set it explicitly (as here) to reuse a specific token.
    SIGSTORE_ID_TOKEN="$(kubectl --kubeconfig .local/kubeconfig/dev.yaml create token cosign-dev -n fulcio-system --audience=sigstore)" \
      make cicd-gcl-run-signing JOB=keyless-sign CICD_GCL_ARGS=--needs

    # Verify the keyless signature (test-blob -> keyless-sign -> keyless-verify).
    make cicd-gcl-run-signing JOB=keyless-verify CICD_GCL_ARGS=--needs

    # Verify the HSM signature (test-blob -> hsm-sign -> hsm-verify).
    make cicd-gcl-run-signing JOB=hsm-verify CICD_GCL_ARGS=--needs
    ```

    Local-run specifics (handled by the `cicd-gcl-run-signing` target, overridable
    via the `CICD_GCL_*` / `SSCS_COSIGN_*` variables):

    - **Job containers run with `--network host`** (`CICD_GCL_NETWORK`) so they can
      reach the self-hosted Sigstore stack and the kind cluster API, both of which
      are proxied onto the host loopback.
    - **`fulcio/rekor/ctlog.localhost` are mapped to `127.0.0.1`** via
      `--extra-host` (`CICD_GCL_EXTRA_HOSTS`), since WSL does not generate
      `*.localhost` host entries inside containers.
    - **Keyless identity defaults to the Kubernetes provider**
      (`SSCS_COSIGN_IDENTITY_PROVIDER=kubernetes`): the target mints a short-lived
      SA token and signs as
      `https://kubernetes.io/namespaces/fulcio-system/serviceaccounts/cosign-dev`.
      To sign as the GitHub OAuth application instead, set
      `SSCS_COSIGN_IDENTITY_PROVIDER=github` and supply `SIGSTORE_ID_TOKEN`
      (`make sscs-cosign-github-token`).
    - **The keyless jobs use the cosign+SoftHSM image** (`KEYLESS_IMAGE`) for local
      runs, because the default cosign image is distroless (no shell) and cannot run
      the job's shell script. Real GitHub CI keeps the cosign image and GitHub
      `id_tokens`.
    - **`test-blob` builds the TLS trust bundle** (`.sigstore/trust-bundle.pem`) from
      the self-signed `fulcio-tls`/`rekor-tls` serving certs and bootstraps the
      kubeconfig from `HSM_KUBECONFIG_DATA` (the kubeconfig file is gitignored).

    > **Gotcha — stale `SIGSTORE_ID_TOKEN`.** The target only mints a fresh SA
    > token when `SIGSTORE_ID_TOKEN` is unset. If a previously minted token is
    > still exported in your shell, it is reused and — once past its 1-hour
    > expiry — Fulcio rejects it with `400 ... token is expired`. Run
    > `unset SIGSTORE_ID_TOKEN` before signing/verifying, or pass a freshly
    > minted token explicitly.

3. Releases

    `FIRMWARE_VERSION` (default `1.0.0`) parameterizes the generic package registry path in **both** `CI/CD` (global variable + both component `package_url` inputs) and the `Makefile` (`SSCS_HSM_PACKAGE_URL`). The `cicd-gcl-run-signing` target injects it into the variables file, so the CI jobs and the Makefile always target the same version. To cut a release (e.g. `1.0.1`) — sign keyless + HSM + public key, publish to the registry, then verify both signatures:

    ```bash
    # Sign (keyless + HSM + public key) and publish to firmware/1.0.1/
    make cicd-gcl-run-signing CICD_GCL_ARGS=--needs FIRMWARE_VERSION=1.0.1

    # Verify the keyless signature (downloads blob + bundle from the registry)
    make sscs-cosign-verify-blob BLOB=firmware.bin REMOTE=1 FIRMWARE_VERSION=1.0.1

    # Verify the HSM signature (downloads blob + bundle, uses the HSM public key)
    make sscs-hsm-cluster-verify BLOB=firmware.bin FIRMWARE_VERSION=1.0.1
    ```

    > [!NOTE]
    > Each release's registry path is **self-contained**: the in-cluster signing Job re-publishes `hsm-public-key.pub` to its own version path after signing. The release key is version-independent (same PVC across versions), so the public key is **identical for every version** — verified `2026-12-02` that `1.0.0` and `1.0.1` publish the same key. `sscs-hsm-cluster-verify` downloads the key from the registry when it is not already present locally, so a fresh checkout can verify a release with no prior state.

## 4. Notes

- **SoftHSM-in-PVC is a testing stand-in.** The token file is only as strong as
  the PVC's encryption at rest. A production HSM would be a network PKCS#11
  endpoint (no local token file); the cosign flow is unchanged.
- **The private key never leaves the token** (created non-exportable:
  `CKA_PRIVATE` + `CKA_SENSITIVE`). Only the public key is exported.
- **The PIN is read from `.env` (`SSCS_HSM_PIN`)** and written to the
  `hsm-pin` Secret by `sscs-hsm-cluster-deploy`. The in-cluster token is on
  a fresh PVC, so its PIN is independent of the host token dir.
- **The `registry-pull` imagePullSecret** must exist in `sigstore-registry`
  (the source); `sscs-hsm-cluster-deploy` copies it into `hsm-system`
  (imagePullSecrets must live in the pod's namespace).
- **Offline flags (cosign v3.1.4):** signing uses
  `--use-signing-config=false --tlog-upload=false`; verification uses
  `--insecure-ignore-tlog` (the trust anchor is the pinned public key, not a
  transparency log). See the sigstore README §2.4 for the full rationale.
- **Token listing uses cosign's `pkcs11-tool` wrapper** (`cosign pkcs11-tool
  list-tokens --module-path …`), not the bare opensc `pkcs11-tool` (which has no
  `--list-tokens` option). The ceremony's idempotency check relies on this.
- **The package registry needs a PAT, not the container-registry creds.** The
  GitHub *generic package registry* (on `github.com`) rejects the
  container-registry credentials (`GITHUB_REGISTRY_USER`/`PASSWORD`) with `401`.
  It requires a Personal/Project Access Token with the `write_package_registry`
  scope. Set `SSCS_HSM_REGISTRY_USER`/`SSCS_HSM_REGISTRY_PASSWORD` (or the
  `hsm-registry` Secret) to that token before using the registry I/O targets
  (`sscs-hsm-registry-upload`, `sscs-hsm-cluster-sign`, `sscs-hsm-cluster-verify`).
  The ceremony's registry push is **best-effort** — it warns and still completes
  when the token is absent or rejected, so the ceremony core (token/key init +
  public key export) is never blocked by registry auth. The per-release public
  key publish happens in the **signing Job** (not the ceremony): after pushing the
  bundle it re-publishes `hsm-public-key.pub` (read from the PVC, re-exported from
  PKCS#11 if missing) to the version path, so every release is self-contained even
  if the one-time ceremony push was skipped.
- **Verification uses the public key PEM, not the `pkcs11:` URI.** cosign's
  verify path opens a long-term PKCS#11 session to read the public key, which
  SoftHSM rejects (`CKR_ARGUMENTS_BAD`). Verify against the exported public key
  file instead — this is also the correct production pattern (consumers verify
  with the published public key, never by opening the HSM).
- **`sscs-hsm-cluster-e2e` is the registry-free control.** It proves the full
  in-cluster signing path (sign → verify PASS → tamper → verify FAIL) without
  any package-registry access, so the HSM flow can be validated before a PAT is
  provisioned.
- **`sscs-cosign-verify-blob` verifies a keyless (OIDC) blob signature** against
  the self-hosted root, asserting the signing identity (same model as
  `sscs-cosign-verify-image`, but for a blob + sigbundle). `REMOTE=1` downloads
  the blob + `<blob>.keyless.sigbundle` from the package registry before
  verifying. Because `test-blob` generates a **random** blob each run, and the
  registry blob is uploaded by `hsm-sign` while the keyless bundle is uploaded by
  `keyless-sign`, the registry pair only matches after a **full** run
  (`make cicd-gcl-run-signing`). Verifying a stale registry blob against a newer
  keyless bundle fails with `invalid signature`.
