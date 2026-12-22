# Changelog

## [2.2.0](https://github.com/sentenz/template-k8s/compare/2.1.20...2.2.0) (2026-12-22)

### Features

* add self-hosted Sigstore signing and verification to kind ([#170](https://github.com/sentenz/template-k8s/issues/170)) ([f8a5cd2](https://github.com/sentenz/template-k8s/commit/f8a5cd2e208e172f78f8aab1f40082c1ff1bf429))

## [2.1.20](https://github.com/sentenz/template-k8s/compare/2.1.19...2.1.20) (2026-12-02)

### Bug Fixes

* **deps:** update kubernetes dependencies ([#172](https://github.com/sentenz/template-k8s/issues/172)) ([0ed21ce](https://github.com/sentenz/template-k8s/commit/0ed21ce016f259cc1368ff4e9cfd428442d9b17a))

## [2.1.19](https://github.com/sentenz/template-k8s/compare/2.1.18...2.1.19) (2026-11-18)

### Bug Fixes

* **deps:** update helm release postgresql to v18.12.20 ([#154](https://github.com/sentenz/template-k8s/issues/154)) ([6f235bb](https://github.com/sentenz/template-k8s/commit/6f235bbc898ba61c1444dd3fe28c7dd1108ee864))

## [2.1.18](https://github.com/sentenz/template-k8s/compare/2.1.17...2.1.18) (2026-11-15)

### Bug Fixes

* **ci:** authenticate Semantic Release with RELEASE_PAT ([#158](https://github.com/sentenz/template-k8s/issues/158)) ([1c74a0b](https://github.com/sentenz/template-k8s/commit/1c74a0b198a6d9f02cf3be5f41a686e2718590e1))
* **ci:** replace RELEASE_PAT with RELEASE_TOKEN for Semantic Release ([5dfbdf6](https://github.com/sentenz/template-k8s/commit/5dfbdf61d1fb41608489715088af1860a7206785))

## [2.1.17](https://github.com/sentenz/template-k8s/compare/2.1.16...2.1.17) (2026-11-14)

### Bug Fixes

* **deps:** update dockerfile container images ([#145](https://github.com/sentenz/template-k8s/issues/145)) ([f8bd98c](https://github.com/sentenz/template-k8s/commit/f8bd98cd0ad4183bf020162c9cded6cc7ec9ba8b))

## [2.1.16](https://github.com/sentenz/template-k8s/compare/2.1.15...2.1.16) (2026-11-01)

### Bug Fixes

* **deps:** update kubernetes dependencies ([#144](https://github.com/sentenz/template-k8s/issues/144)) ([df1eb67](https://github.com/sentenz/template-k8s/commit/df1eb6700a4cfea3c832c2f50ed671fe86365257))

## [2.1.15](https://github.com/sentenz/template-k8s/compare/2.1.14...2.1.15) (2026-10-01)

### Bug Fixes

* **deps:** update helm release traefik to v41.6.1 ([#131](https://github.com/sentenz/template-k8s/issues/131)) ([6a9e82c](https://github.com/sentenz/template-k8s/commit/6a9e82c4cc6644e889b0d3698672b00e71453cad))

## [2.1.14](https://github.com/sentenz/template-k8s/compare/2.1.13...2.1.14) (2026-09-29)

### Bug Fixes

* **deps:** update kubernetes dependencies ([#91](https://github.com/sentenz/template-k8s/issues/91)) ([47b0efd](https://github.com/sentenz/template-k8s/commit/47b0efd9901d6e814274b3b71ca985834843b143))

## [2.1.13](https://github.com/sentenz/template-k8s/compare/2.1.12...2.1.13) (2026-09-29)

### Bug Fixes

* group development TLS fixtures under cluster secrets ([#126](https://github.com/sentenz/template-k8s/issues/126)) ([64bd0bd](https://github.com/sentenz/template-k8s/commit/64bd0bdef07642d310de223a012331a0444b104e))

## [2.1.12](https://github.com/sentenz/template-k8s/compare/2.1.11...2.1.12) (2026-08-30)

### Bug Fixes

* **deps:** update kindest/node docker tag to v1.37.0 ([#107](https://github.com/sentenz/template-k8s/issues/107)) ([19eba9b](https://github.com/sentenz/template-k8s/commit/19eba9bb4c7c49da1b76bb2a1247de8f4b3f0686))

## [2.1.11](https://github.com/sentenz/template-k8s/compare/2.1.10...2.1.11) (2026-08-02)

### Bug Fixes

* **deps:** update helm chart updates ([#82](https://github.com/sentenz/template-k8s/issues/82)) ([fa85c3d](https://github.com/sentenz/template-k8s/commit/fa85c3d8c6ea429608c8b9ff5ff024d6859d61dd))

## [2.1.10](https://github.com/sentenz/template-k8s/compare/2.1.9...2.1.10) (2026-07-28)

### Bug Fixes

* **deps:** update docker.io/renovate/renovate docker tag to v43.285.0 ([#65](https://github.com/sentenz/template-k8s/issues/65)) ([e13ebbe](https://github.com/sentenz/template-k8s/commit/e13ebbe81224dd6b199f5155a60b85991680eac6))

## [2.1.9](https://github.com/sentenz/template-k8s/compare/2.1.8...2.1.9) (2026-07-27)

### Bug Fixes

* **traefik:** migrate v41 log values ([b68f669](https://github.com/sentenz/template-k8s/commit/b68f6695e51213eecdd1c621b48a2bd66d4cefc2))

## [2.1.8](https://github.com/sentenz/template-k8s/compare/2.1.7...2.1.8) (2026-07-27)

### Bug Fixes

* **renovate:** require image paths in action regex ([37d34c6](https://github.com/sentenz/template-k8s/commit/37d34c623216639a6f7ada60054431ffbfa0e6ce))
* **renovate:** update Renovate action version and remove cron comment ([34aa35a](https://github.com/sentenz/template-k8s/commit/34aa35a83e5f2cb3006ae574d7416984b932186f))

## [2.1.7](https://github.com/sentenz/template-k8s/compare/2.1.6...2.1.7) (2026-07-27)

### Bug Fixes

* update Renovate token to use RENOVATE_TOKEN ([ef7cc83](https://github.com/sentenz/template-k8s/commit/ef7cc83503b84554f7fa75960d8ed000f70819a9))

## [2.1.6](https://github.com/sentenz/template-k8s/compare/2.1.5...2.1.6) (2026-07-27)

### Bug Fixes

* resolve renovate branch write permission ([#56](https://github.com/sentenz/template-k8s/issues/56)) ([d814789](https://github.com/sentenz/template-k8s/commit/d814789fbe92b4e51a174064ac7d88e113ff07e1))

## [2.1.5](https://github.com/sentenz/template-k8s/compare/2.1.4...2.1.5) (2026-07-26)

### Bug Fixes

* bump k8s tools version in Dockerfile ([493119d](https://github.com/sentenz/template-k8s/commit/493119d0e8ff7ee4742d7269969cf187117f90a4))

## [2.1.4](https://github.com/sentenz/template-k8s/compare/2.1.3...2.1.4) (2026-07-26)

### Bug Fixes

* **deps:** bump k8s tools version bootstrap.sh ([cc9f704](https://github.com/sentenz/template-k8s/commit/cc9f7040cad0a1322cc09d9326af72995d42a785))

## [2.1.3](https://github.com/sentenz/template-k8s/compare/2.1.2...2.1.3) (2026-07-25)

### Bug Fixes

* update installer Helm default ([c937db6](https://github.com/sentenz/template-k8s/commit/c937db640843e1cfcf2d2f61621a2fb43d16b558))
* update Kind action Helm default ([dd010c4](https://github.com/sentenz/template-k8s/commit/dd010c4eab90435dbb9a3f70bda0111c079af385))
* upgrade Helm to v4.2.2 ([f42dd89](https://github.com/sentenz/template-k8s/commit/f42dd89aa3eb5aa7908332c33622994e425b0902))
* use patched Helm release in container CI ([824bcf8](https://github.com/sentenz/template-k8s/commit/824bcf8fbe3178765504d65c84a182b13641d7aa))

## [2.1.2](https://github.com/sentenz/template-k8s/compare/2.1.1...2.1.2) (2026-07-21)

### Bug Fixes

* **kind:** publish on unprefixed semantic release tags ([dc82cb4](https://github.com/sentenz/template-k8s/commit/dc82cb4f119a7c2071f37dc1f51187cb8fe1add3))

## [2.1.1](https://github.com/sentenz/template-k8s/compare/2.1.0...2.1.1) (2026-07-21)

### Bug Fixes

* **kind:** publish image on semantic version tags ([d6ff073](https://github.com/sentenz/template-k8s/commit/d6ff073e52b6bbab1425ad77db6ad774c35822a5))

## [2.1.0](https://github.com/sentenz/template-k8s/compare/2.0.4...2.1.0) (2026-07-21)

### Features

* **kind:** add containerized kind CLI ([b97c22a](https://github.com/sentenz/template-k8s/commit/b97c22a2fd0326ccfab3ffbf16595e8948ae4d3d))

### Bug Fixes

* **kind:** address container workflow review feedback ([d8c405d](https://github.com/sentenz/template-k8s/commit/d8c405da2a6d001375b3d81dbaa838b64b5a64e3))
* **kind:** gate publication on platform scans ([bbde907](https://github.com/sentenz/template-k8s/commit/bbde907dde2c787c2525a4b9cc845c9a76069fb9))
* **kind:** refresh Alpine runtime dependencies ([9bcaf1b](https://github.com/sentenz/template-k8s/commit/9bcaf1b1057ff69696e80e74b8d0943be1c7a1e9))
* **trivy:** use repository-local cache paths ([05e4e77](https://github.com/sentenz/template-k8s/commit/05e4e77abfd804a2a6fcb68bb4272ffb1686aae4))

## [2.0.4](https://github.com/sentenz/template-k8s/compare/2.0.3...2.0.4) (2026-07-21)

### Bug Fixes

* resolve Dependency-Track chart v2 deployment values ([#43](https://github.com/sentenz/template-k8s/issues/43)) ([ea1fe33](https://github.com/sentenz/template-k8s/commit/ea1fe33950e6b6edf5104c30791e75d9fa5b0f0d))

## [2.0.3](https://github.com/sentenz/template-k8s/compare/2.0.2...2.0.3) (2026-07-21)

### Bug Fixes

* update dependency-track chart version to 2.0.0-rc.3 in kustomization.yaml ([bcc7919](https://github.com/sentenz/template-k8s/commit/bcc79197948fa2a57516d973fa619c97807c4c90))

## [2.0.2](https://github.com/sentenz/template-k8s/compare/2.0.1...2.0.2) (2026-07-21)

### Bug Fixes

* update ingress resource names to match service names in patch-dependency-track-ingress.yaml ([390b5ab](https://github.com/sentenz/template-k8s/commit/390b5ab33fd8eab1695d662323da262725c541a0))

## [2.0.1](https://github.com/sentenz/template-k8s/compare/2.0.0...2.0.1) (2026-07-21)

### Bug Fixes

* modidy kustomize patch target for dependency-track frontend ([e4982f8](https://github.com/sentenz/template-k8s/commit/e4982f8c2bf6f68de353c04206fee18b7b9a4362))

## [2.0.0](https://github.com/sentenz/template-k8s/compare/1.0.0...2.0.0) (2026-07-19)

### ⚠ BREAKING CHANGES

* local Kubernetes development now uses Kind instead of the Docker Compose-based K3s environment
* the previous K3s Docker Compose definition and the obsolete `examples/config/` paths have been removed
* local cluster configuration now resides in `config/kind-config.yaml`, and the generated kubeconfig is written to `config/kubeconfig.yaml`
* use `make k8s-setup` and `make k8s-teardown` for the local cluster lifecycle

### Code Refactoring

* migrate local Kubernetes development from K3s to Kind ([#36](https://github.com/sentenz/template-k8s/issues/36)) ([d88deb7](https://github.com/sentenz/template-k8s/commit/d88deb72dc9b49e4be69466958e11fdbb73e93f4))

# 1.0.0 (2026-01-05)


### Bug Fixes

* create an Ingress object for Traefik to patch Dependency Track API and Frontend on separate hostnames ([d4e49d2](https://github.com/sentenz/template-k8s/commit/d4e49d2ec8695eacc67365d21c20330c54edec95))


### Features

* enable external Load Balancer using `servicelb` within k3s ([8549ecb](https://github.com/sentenz/template-k8s/commit/8549ecb47ea64aaf516ac4fb60ad69fe8c0177e2))
* expose applications in K3s with `ClusterIP` with Traefik instead of `NodePort` ([5229b3e](https://github.com/sentenz/template-k8s/commit/5229b3e6ce8d6394ef782f9c1875254b14085f66))
