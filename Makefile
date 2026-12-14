# SPDX-License-Identifier: Apache-2.0

# Load Dotenv Files

DOTENV_FILES := $(filter-out %.enc,$(wildcard .env .env.*))
ifneq ($(strip $(DOTENV_FILES)),)
	include $(DOTENV_FILES)
	export
endif

# Define Variables

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.ONESHELL:

HELM_RELEASE_NAME ?= mychart
HELM_VENDOR_DIR ?= vendor/helm
HELM_CHART_DIR ?=
HELM_CHART_NAME ?=
HELM_CHART_VERSION ?=
HELM_CHART_REPO ?=
HELM_VALUES_FILE ?= values.yaml
K8S_IMAGE_TAG ?= latest
K8S_NAMESPACE ?= default
K8S_ENV ?= dev
K8S_ENV := $(strip $(K8S_ENV))
K8S_CLUSTER_DIR ?= clusters
K8S_ENVIRONMENTS ?= $(notdir $(patsubst %/,%,$(dir $(wildcard $(K8S_CLUSTER_DIR)/*/kustomization.yaml))))
K8S_CLUSTER_PATH ?= $(K8S_CLUSTER_DIR)/$(K8S_ENV)
K8S_KUBECONFIG_DIR ?= .local/kubeconfig
K8S_KUBECONFIG ?= $(K8S_KUBECONFIG_DIR)/$(K8S_ENV).yaml
K8S_RENDER_FILE ?= render/kustomize/$(K8S_ENV).yaml
KIND_CLUSTER_NAME ?= template-k8s
KIND_CONFIG ?= $(K8S_CLUSTER_PATH)/kind-cluster.yaml

# ─── General ─────────────────────────────────────────────────────────────────────────────────────

default: help

# NOTE Targets MUST have a leading comment line starting with `##` to be included in the list. See the targets below for examples.
#
## Display help message with a list of available tasks and their descriptions
help:
	@awk 'BEGIN {printf "Tasks\n\tA collection of tasks used in the current project.\n\n"}'
	@awk 'BEGIN {printf "Usage\n\tmake $(shell tput -Txterm setaf 6)<task>$(shell tput -Txterm sgr0)\n\n"}' $(MAKEFILE_LIST)
	@awk '/^##/{c=substr($$0,3);next}c&&/^[[:alpha:]][[:alnum:]_-]+:/{print "$(shell tput -Txterm setaf 6)\t" substr($$1,1,index($$1,":")) "$(shell tput -Txterm sgr0)",c}1{c=0}' $(MAKEFILE_LIST) | column -s: -t
.PHONY: help

# ─── Setup & Teardown ────────────────────────────────────────────────────────────────────────────

# NOTE Privileged task may require elevated permissions (e.g., sudo) to execute.
#
## Initialize a software development workspace with requisites
bootstrap:
	cd $(@D)/scripts && ./bootstrap.sh
.PHONY: bootstrap

# NOTE Privileged task may require elevated permissions (e.g., sudo) to execute.
#
## Install and configure all dependencies essential for development
setup:
	cd $(@D)/scripts && ./setup.sh
.PHONY: setup

# NOTE Privileged task may require elevated permissions (e.g., sudo) to execute.
#
## Remove development artifacts and restore the host to its pre-setup state
teardown:
	cd $(@D)/scripts && ./teardown.sh
.PHONY: teardown

# ─── Git Hooks Manager ───────────────────────────────────────────────────────────────────────────

## Initialize Lefthook Git hooks in the local repository
githooks-lefthook-initialize:
	lefthook install --force
.PHONY: githooks-lefthook-initialize

## Deinitialize Lefthook Git hooks from the local repository
githooks-lefthook-deinitialize:
	lefthook uninstall
.PHONY: githooks-lefthook-deinitialize

# ─── Skills Manager ──────────────────────────────────────────────────────────────────────────────

## Provision new Agent Skills into the project environment
agent-skills-add:
	DISABLE_TELEMETRY=1 \
	npx skills add sentenz/skills -y
.PHONY: agent-skills-add

## Synchronize and update existing Agent Skills in the project environment
agent-skills-update:
	DISABLE_TELEMETRY=1 \
	npx skills update --source sentenz/skills -y
.PHONY: agent-skills-update

# ─── Kubernetes Manager ──────────────────────────────────────────────────────────────────────────

# K8S_KIND_IMAGE ?= $(notdir $(shell git rev-parse --show-toplevel 2>/dev/null)):$(or $(shell git tag --sort=-creatordate | head -n 1),latest)
K8S_KIND_IMAGE ?= ghcr.io/sentenz/k8s:2.1.18@sha256:529b91b6e8d384db62fa60ae4c3e040c97c1a46db21aef0f157295110215dba5

# Validate the selected cluster composition before Kubernetes operations
k8s-validate:
	@if [[ "$(words $(K8S_ENV))" -ne 1 || -z "$(filter $(K8S_ENVIRONMENTS),$(K8S_ENV))" ]]; then \
		echo "error: K8S_ENV must be exactly one of: $(K8S_ENVIRONMENTS)" >&2; \
		exit 1; \
	fi
	@if [[ ! -f "$(K8S_CLUSTER_PATH)/kustomization.yaml" ]]; then \
		echo "error: Kubernetes cluster composition not found: $(K8S_CLUSTER_PATH)/kustomization.yaml" >&2; \
		exit 1; \
	fi
.PHONY: k8s-validate

## Bootstrap the selected local Kubernetes cluster using Kind
k8s-bootstrap: k8s-validate
	@if [[ ! -f "$(KIND_CONFIG)" ]]; then \
		echo "error: Kind cluster configuration not found for '$(K8S_ENV)': $(KIND_CONFIG)" >&2; \
		exit 1; \
	fi

	@mkdir -p "$(dir $(K8S_KUBECONFIG))"
	@if [[ ! -e "$(K8S_KUBECONFIG)" ]]; then \
		install -m 0644 /dev/null "$(K8S_KUBECONFIG)"; \
	fi

	docker run --rm --user root --network host --volume /var/run/docker.sock:/var/run/docker.sock --volume "$(CURDIR):/workspace" --workdir /workspace \
		"$(K8S_KIND_IMAGE)" kind create cluster --name "$(KIND_CLUSTER_NAME)" --config "$(KIND_CONFIG)" --kubeconfig "$(K8S_KUBECONFIG)" --wait 5m
.PHONY: k8s-bootstrap

## Tear down the selected local Kubernetes Kind cluster
k8s-teardown:
	docker run --rm --user root --network host --volume /var/run/docker.sock:/var/run/docker.sock \
		"$(K8S_KIND_IMAGE)" kind delete cluster --name "$(KIND_CLUSTER_NAME)"

	@rm -f "$(K8S_KUBECONFIG)"
.PHONY: k8s-teardown

K8S_TOOLS_IMAGE ?= alpine/k8s:1.37.3@sha256:13dc944ef9f90986517337e9145e0f25457a825ff2b5c285e06252542326e5aa
K8S_TOOLS_ALIAS := docker run --rm --network host --volume "$(CURDIR):/workspace" --workdir /workspace "$(K8S_TOOLS_IMAGE)"

# Interactive user confirmation before proceeding with Kubernetes Deploy & Destroy
k8s-confirm:
	@read -r -p "Confirm: Proceed with Kubernetes environment '$(K8S_ENV)' from '$(K8S_CLUSTER_PATH)'? [yes-$(K8S_ENV) / no] " confirm; \
		if [[ "$$confirm" != "yes-$(K8S_ENV)" ]]; then \
			echo "Aborted."; \
			exit 1; \
		fi
.PHONY: k8s-confirm

## Render the selected Kubernetes cluster composition
k8s-render: k8s-validate
	@mkdir -p "$(dir $(K8S_RENDER_FILE))"
	@set -euo pipefail; \
	output="$$(mktemp "$(K8S_RENDER_FILE).XXXXXX")"; \
	trap 'rm -f "$$output"' EXIT HUP INT TERM; \
	$(K8S_TOOLS_ALIAS) kustomize build "$(K8S_CLUSTER_PATH)" --enable-helm --load-restrictor=LoadRestrictionsNone > "$$output"; \
	mv "$$output" "$(K8S_RENDER_FILE)"
.PHONY: k8s-render

## Deploy the selected Kubernetes cluster composition
k8s-deploy: k8s-validate k8s-confirm
	@$(K8S_TOOLS_ALIAS) kustomize build "$(K8S_CLUSTER_PATH)" --enable-helm --load-restrictor=LoadRestrictionsNone \
		| kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
.PHONY: k8s-deploy

## Destroy the selected Kubernetes cluster composition
k8s-destroy: k8s-validate k8s-confirm
	@$(K8S_TOOLS_ALIAS) kustomize build "$(K8S_CLUSTER_PATH)" --enable-helm --load-restrictor=LoadRestrictionsNone \
		| kubectl delete --kubeconfig "$(K8S_KUBECONFIG)" -f -
.PHONY: k8s-destroy

# Observe all services across all namespaces
k8s-observability-service:
	$(K8S_TOOLS_ALIAS) kubectl get services --kubeconfig $(K8S_KUBECONFIG)
.PHONY: k8s-observability-service

# Observe all namespaces
k8s-observability-namespace:
	$(K8S_TOOLS_ALIAS) kubectl get namespaces --kubeconfig $(K8S_KUBECONFIG)
.PHONY: k8s-observability-namespace

# Observe all pods across all namespaces
k8s-observability-pod:
	$(K8S_TOOLS_ALIAS) kubectl get pods -A --kubeconfig $(K8S_KUBECONFIG)
.PHONY: k8s-observability-pod

# Observe all ingress controllers across all namespaces
k8s-observability-controller:
	$(K8S_TOOLS_ALIAS) kubectl get ingressclass --kubeconfig $(K8S_KUBECONFIG)
.PHONY: k8s-observability-controller

## Aggregate Kubernetes observability for services, namespaces, ingress controllers, and pods
k8s-observability:
	@echo "──── K8s Services ────────────────────────────────────────────────────────────────────────"
	@$(MAKE) -s k8s-observability-service
	@echo "──── K8s Namespaces ──────────────────────────────────────────────────────────────────────"
	@$(MAKE) -s k8s-observability-namespace
	@echo "──── K8s Ingress Controllers ─────────────────────────────────────────────────────────────"
	@$(MAKE) -s k8s-observability-controller
	@echo "──── K8s Pods ────────────────────────────────────────────────────────────────────────────"
	@$(MAKE) -s k8s-observability-pod
.PHONY: k8s-observability

# ─── Helm Charts ─────────────────────────────────────────────────────────────────────────────────

K8S_HELM_IMAGE ?= alpine/helm:4.3.3@sha256:7a67b35df96f2ebc295072d4748a82853224c8ea70eed5aaddc107482d0589ba
K8S_HELM_ALIAS := docker run --rm -v "$(CURDIR):/workspace" -w /workspace "$(K8S_HELM_IMAGE)"
# Extra `helm template` --set arguments. Defaults to pinning `image.tag`; charts
# that pin images by digest (e.g. the Sigstore charts) override this to empty.
HELM_SET_ARGS ?= --set image.tag=$(K8S_IMAGE_TAG)
HELM_DEPENDENCY_TRACK_CHART_DIR = $(firstword $(wildcard $(HELM_VENDOR_DIR)/dependency-track-*/dependency-track))
HELM_POSTGRESQL_CHART_DIR = $(firstword $(wildcard $(HELM_VENDOR_DIR)/postgresql-*/postgresql))
HELM_TRAEFIK_CHART_DIR = $(firstword $(wildcard $(HELM_VENDOR_DIR)/traefik-*/traefik))
HELM_FULCIO_CHART_DIR = $(firstword $(wildcard $(HELM_VENDOR_DIR)/fulcio-*/fulcio))
HELM_REKOR_CHART_DIR = $(firstword $(wildcard $(HELM_VENDOR_DIR)/rekor-*/rekor))
HELM_MYSQL_CHART_DIR = $(firstword $(wildcard $(HELM_VENDOR_DIR)/mysql-*/mysql))

## Vendor a Helm chart into Kustomize-compatible local storage
helm-vendor:
	@if [[ -z "$(HELM_CHART_NAME)" || -z "$(HELM_CHART_VERSION)" || -z "$(HELM_CHART_REPO)" ]]; then \
		echo "usage: make helm-vendor HELM_CHART_NAME=<name> HELM_CHART_VERSION=<version> HELM_CHART_REPO=<repo>" >&2; \
		exit 1; \
	fi
	@if ! [[ "$(HELM_CHART_NAME)" =~ ^[A-Za-z0-9._-]+$$ ]]; then \
		echo "error: invalid HELM_CHART_NAME '$(HELM_CHART_NAME)'" >&2; \
		exit 1; \
	fi
	@mkdir -p "$(HELM_VENDOR_DIR)"
	@rm -rf "$(HELM_VENDOR_DIR)/$(HELM_CHART_NAME)-"*
	@target="$(HELM_VENDOR_DIR)/$(HELM_CHART_NAME)-$(HELM_CHART_VERSION)"; \
		mkdir -p "$$target"; \
		$(K8S_HELM_ALIAS) pull "$(HELM_CHART_NAME)" \
			--repo "$(HELM_CHART_REPO)" \
			--version "$(HELM_CHART_VERSION)" \
			--untar \
			--untardir "$$target"
.PHONY: helm-vendor

# Render Helm charts templates with specified parameters
helm-render:
	@if [[ -z "$(HELM_CHART_DIR)" || ! -d "$(HELM_CHART_DIR)" ]]; then \
		echo "error: HELM_CHART_DIR must reference a vendored chart directory" >&2; \
		exit 1; \
	fi
	@if [[ ! -f "$(HELM_VALUES_FILE)" ]]; then \
		echo "error: Helm values file not found: $(HELM_VALUES_FILE)" >&2; \
		exit 1; \
	fi
	$(K8S_HELM_ALIAS) template \
		$(HELM_RELEASE_NAME) \
		$(HELM_CHART_DIR) \
		--namespace=$(K8S_NAMESPACE) \
		--values=$(HELM_VALUES_FILE) \
		$(HELM_SET_ARGS) \
		--output-dir=./render/charts
.PHONY: helm-render

# Render vendored Helm chart for Dependency-Track
helm-render-dependency-track:
	@$(MAKE) helm-render \
		HELM_RELEASE_NAME=dependency-track \
		HELM_CHART_DIR="$(HELM_DEPENDENCY_TRACK_CHART_DIR)" \
		HELM_VALUES_FILE="$(HELM_DEPENDENCY_TRACK_CHART_DIR)/values.yaml" \
		K8S_NAMESPACE=default \
		K8S_IMAGE_TAG="v1.0.0"
.PHONY: helm-render-dependency-track

# Render vendored Helm chart for Traefik
helm-render-traefik:
	@$(MAKE) helm-render \
		HELM_RELEASE_NAME=traefik \
		HELM_CHART_DIR="$(HELM_TRAEFIK_CHART_DIR)" \
		HELM_VALUES_FILE="$(HELM_TRAEFIK_CHART_DIR)/values.yaml" \
		K8S_NAMESPACE=default \
		K8S_IMAGE_TAG="v3.0.0"
.PHONY: helm-render-traefik

# Render vendored Helm chart for PostgreSQL
helm-render-postgresql:
	@$(MAKE) helm-render \
		HELM_RELEASE_NAME=postgresql \
		HELM_CHART_DIR="$(HELM_POSTGRESQL_CHART_DIR)" \
		HELM_VALUES_FILE="$(HELM_POSTGRESQL_CHART_DIR)/values.yaml" \
		K8S_NAMESPACE=default \
		K8S_IMAGE_TAG="v16.0.0"
.PHONY: helm-render-postgresql

# Render vendored Helm chart for Fulcio
helm-render-fulcio:
	@$(MAKE) helm-render \
		HELM_RELEASE_NAME=fulcio \
		HELM_CHART_DIR="$(HELM_FULCIO_CHART_DIR)" \
		HELM_VALUES_FILE="$(HELM_FULCIO_CHART_DIR)/values.yaml" \
		K8S_NAMESPACE=fulcio-system \
		HELM_SET_ARGS=""
.PHONY: helm-render-fulcio

# Render vendored Helm chart for Rekor
helm-render-rekor:
	@$(MAKE) helm-render \
		HELM_RELEASE_NAME=rekor \
		HELM_CHART_DIR="$(HELM_REKOR_CHART_DIR)" \
		HELM_VALUES_FILE="$(HELM_REKOR_CHART_DIR)/values.yaml" \
		K8S_NAMESPACE=rekor-system \
		HELM_SET_ARGS=""
.PHONY: helm-render-rekor

# Render vendored Helm chart for the dedicated Sigstore MySQL instance
helm-render-mysql-sigstore:
	@$(MAKE) helm-render \
		HELM_RELEASE_NAME=mysql-sigstore \
		HELM_CHART_DIR="$(HELM_MYSQL_CHART_DIR)" \
		HELM_VALUES_FILE="$(HELM_MYSQL_CHART_DIR)/values.yaml" \
		K8S_NAMESPACE=mysql-sigstore
.PHONY: helm-render-mysql-sigstore

## Render all vendored Helm charts
helm-render-charts:
	@$(MAKE) -s helm-render-dependency-track
	@$(MAKE) -s helm-render-traefik
	@$(MAKE) -s helm-render-postgresql
	@$(MAKE) -s helm-render-fulcio
	@$(MAKE) -s helm-render-rekor
	@$(MAKE) -s helm-render-mysql-sigstore
.PHONY: helm-render-charts

# ─── Dependency Manager ──────────────────────────────────────────────────────────────────────────

DEPENDENCY_RENOVATE_IMAGE ?= docker.io/renovate/renovate:45.25.3@sha256:46f9ee693b7dddb57e3587998ad9897b0101a494787a0a5d5bfc6e305e91bd18
DEPENDENCY_RENOVATE_ALIAS := docker run --rm -v "${PWD}:/workspace" -w /workspace -e LOG_LEVEL=debug -e RENOVATE_REPOSITORIES -e RENOVATE_TOKEN=$(RENOVATE_TOKEN) "$(DEPENDENCY_RENOVATE_IMAGE)"

## Update project dependencies locally using Renovate and generate a report
dependency-renovate-update:
	@mkdir -p logs/dependency

	$(DEPENDENCY_RENOVATE_ALIAS) renovate --platform=local --repository-cache=reset > logs/dependency/renovate.log 2>&1
.PHONY: dependency-renovate-update

# ─── SBOM Manager ────────────────────────────────────────────────────────────────────────────────

SBOM_CONTAINER_IMAGE ?= github.com/sbom:1.1.9@sha256:daa7fbeb2158141917aa1267422055a1c523be064a65b9cfe2ada9f6e95e029e
SBOM_CONTAINER_ALIAS := docker run --rm --network=host --add-host=dependency-track.localhost:127.0.0.1 -v "${PWD}:/workspace" -w /workspace "$(SBOM_CONTAINER_IMAGE)"
SBOM_FILE ?= logs/sbom/sbom-image.cdx.json

# Usage: make sbom-upload SBOM_FILE=<path-to-sbom-file>
#
## Upload SBOM to the SCA platform and generate a report
sbom-upload:
	@mkdir -p logs/sbom

	$(SBOM_CONTAINER_ALIAS) upload --file "$(SBOM_FILE)" 2>&1 | tee logs/sbom/upload.log
.PHONY: sbom-upload

# ─── Dependency-Track Manager ────────────────────────────────────────────────────────────────────

DTRACK_TOOLS_DIR ?= apps/dependency-track/tools
DTRACK_TOOLS_FILE ?= $(DTRACK_TOOLS_DIR)/portfolio-export.json
DTRACK_USERS_FILE ?= $(DTRACK_TOOLS_DIR)/users.json
DTRACK_OSV_FILE ?= $(DTRACK_TOOLS_DIR)/osv-config-export.json
DTRACK_POLICIES_FILE ?= $(DTRACK_TOOLS_DIR)/policies-export.json
DTRACK_VULN_POLICIES_FILE ?= $(DTRACK_TOOLS_DIR)/vuln-policies-export.json
DTRACK_VIOLATION_AUDIT_FILE ?= $(DTRACK_TOOLS_DIR)/violation-audit-export.json
DTRACK_NOTIFICATIONS_FILE ?= $(DTRACK_TOOLS_DIR)/notifications-export.json
DTRACK_SERVICE_ACCOUNTS_FILE ?= $(DTRACK_TOOLS_DIR)/service-accounts-export.json
DTRACK_PROJECT ?=
DTRACK_URL ?= https://dependency-track.localhost
DTRACK_TOKEN ?= odt_SbZ5Borx_MhFRguK1eTES4L7d1Tu3NQcja1r7jzSH

# Usage: make dtrack-validate DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
# Validate Dependency-Track connection variables are provided
dtrack-validate:
	@if [[ -z "$(DTRACK_URL)" ]]; then \
		echo "error: DTRACK_URL is required (e.g. https://dependency-track.localhost)" >&2; \
		exit 1; \
	fi
	@if [[ -z "$(DTRACK_TOKEN)" ]]; then \
		echo "error: DTRACK_TOKEN is required (admin API token)" >&2; \
		exit 1; \
	fi
.PHONY: dtrack-validate

# Usage: make dtrack-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the Dependency-Track portfolio (projects, teams, permissions, ACLs, tags, users) to JSON
dtrack-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-portfolio.py" --out "$(DTRACK_TOOLS_FILE)"
.PHONY: dtrack-export

# Usage: make dtrack-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview importing the Dependency-Track portfolio into the target instance (no changes)
dtrack-import-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-portfolio.py" --export "$(DTRACK_TOOLS_FILE)" --dry-run
.PHONY: dtrack-import-dry-run

# Usage: make dtrack-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Import the Dependency-Track portfolio (projects, teams, permissions, ACLs, tags) into the target instance
dtrack-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-portfolio.py" --export "$(DTRACK_TOOLS_FILE)"
.PHONY: dtrack-import

# Usage: make dtrack-import-users DTRACK_URL=<base-url> DTRACK_TOKEN=<token> DTRACK_USERS_FILE=<users-file>
#
## Import the Dependency-Track portfolio including managed users (requires DTRACK_USERS_FILE)
dtrack-import-users: dtrack-validate
	@if [[ ! -f "$(DTRACK_USERS_FILE)" ]]; then \
		echo "error: users file not found: $(DTRACK_USERS_FILE) (copy users.template.json and set passwords)" >&2; \
		exit 1; \
	fi
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-portfolio.py" --export "$(DTRACK_TOOLS_FILE)" --users "$(DTRACK_USERS_FILE)"
.PHONY: dtrack-import-users

# Usage: make dtrack-import-service-accounts DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Import the Dependency-Track portfolio including service accounts (5.2.0+).
## Re-issues one API key per service account; the plain-text key is printed once to stderr.
dtrack-import-service-accounts: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-portfolio.py" --export "$(DTRACK_TOOLS_FILE)" --service-accounts
.PHONY: dtrack-import-service-accounts

# Usage: make dtrack-create-service-accounts DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Create a service account for each automation (CI) team and issue one API key each.
## Idempotent; the plain-text key is printed once to stderr. Add --rotate to re-issue existing keys.
dtrack-create-service-accounts: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/create-service-accounts.py"
.PHONY: dtrack-create-service-accounts

# Usage: make dtrack-service-accounts-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the Dependency-Track service accounts (v2) to JSON
dtrack-service-accounts-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-service-accounts.py" --out "$(DTRACK_SERVICE_ACCOUNTS_FILE)"
.PHONY: dtrack-service-accounts-export

# Usage: make dtrack-service-accounts-dry-run DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview applying the Dependency-Track service accounts (no changes)
dtrack-service-accounts-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-service-accounts.py" --export "$(DTRACK_SERVICE_ACCOUNTS_FILE)" --dry-run
.PHONY: dtrack-service-accounts-dry-run

# Usage: make dtrack-service-accounts-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Apply the Dependency-Track service accounts (v2) to the target instance.
## Re-issues one API key per created account; the plain-text key is printed once to stderr.
dtrack-service-accounts-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-service-accounts.py" --export "$(DTRACK_SERVICE_ACCOUNTS_FILE)"
.PHONY: dtrack-service-accounts-import

# Usage: make dtrack-osv-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the OSV vulnerability data source config (ecosystems + settings) to JSON
dtrack-osv-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-osv-config.py" --out "$(DTRACK_OSV_FILE)"
.PHONY: dtrack-osv-export

# Usage: make dtrack-osv-import-dry-run DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview applying the OSV data source config to the target instance (no changes)
dtrack-osv-import-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-osv-config.py" --export "$(DTRACK_OSV_FILE)" --dry-run
.PHONY: dtrack-osv-import-dry-run

# Usage: make dtrack-osv-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Apply the OSV data source config to the target instance and trigger a mirror
dtrack-osv-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-osv-config.py" --export "$(DTRACK_OSV_FILE)" --mirror
.PHONY: dtrack-osv-import

# Usage: make dtrack-policies-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the Dependency-Track policies (e.g. CVE alarms) to JSON
dtrack-policies-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-policies.py" --out "$(DTRACK_POLICIES_FILE)"
.PHONY: dtrack-policies-export

# Usage: make dtrack-policies-dry-run DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview applying the Dependency-Track policies (e.g. CVE alarms) to the target instance (no changes)
dtrack-policies-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-policies.py" --export "$(DTRACK_POLICIES_FILE)" --dry-run
.PHONY: dtrack-policies-dry-run

# Usage: make dtrack-policies-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Apply the Dependency-Track policies (e.g. CVE alarms) to the target instance
dtrack-policies-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-policies.py" --export "$(DTRACK_POLICIES_FILE)"
.PHONY: dtrack-policies-import

# Usage: make dtrack-notifications-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the Dependency-Track notification rules to JSON
dtrack-notifications-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-notifications.py" --out "$(DTRACK_NOTIFICATIONS_FILE)"
.PHONY: dtrack-notifications-export

# Usage: make dtrack-notifications-dry-run DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview applying the Dependency-Track notification rules (no changes)
dtrack-notifications-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-notifications.py" --export "$(DTRACK_NOTIFICATIONS_FILE)" --dry-run
.PHONY: dtrack-notifications-dry-run

# Usage: make dtrack-notifications-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Apply the Dependency-Track notification rules (e.g. policy violation email alerts)
dtrack-notifications-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-notifications.py" --export "$(DTRACK_NOTIFICATIONS_FILE)"
.PHONY: dtrack-notifications-import

# ─── Vulnerability policies (v2) ─────────────────────────────────────────────────────────────────

# Usage: make dtrack-vuln-policies-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the Dependency-Track vulnerability policies (v2, CEL-based) to JSON
dtrack-vuln-policies-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-vuln-policies.py" --out "$(DTRACK_VULN_POLICIES_FILE)"
.PHONY: dtrack-vuln-policies-export

# Usage: make dtrack-vuln-policies-dry-run DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview applying the Dependency-Track vulnerability policies (no changes)
dtrack-vuln-policies-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-vuln-policies.py" --export "$(DTRACK_VULN_POLICIES_FILE)" --dry-run
.PHONY: dtrack-vuln-policies-dry-run

# Usage: make dtrack-vuln-policies-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Apply the Dependency-Track vulnerability policies (v2, CEL-based) to the target instance
dtrack-vuln-policies-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-vuln-policies.py" --export "$(DTRACK_VULN_POLICIES_FILE)"
.PHONY: dtrack-vuln-policies-import

# ─── Policy violation audit (triage) ─────────────────────────────────────────────────────────────

# Usage: make dtrack-violation-audit-export DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Export the policy-violation audit trail (analysis state, suppression, comments) to JSON
dtrack-violation-audit-export: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-violation-audit.py" --out "$(DTRACK_VIOLATION_AUDIT_FILE)"
.PHONY: dtrack-violation-audit-export

# Usage: make dtrack-violation-audit-dry-run DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Preview re-applying the recorded violation analysis decisions (no changes)
dtrack-violation-audit-dry-run: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-violation-audit.py" --export "$(DTRACK_VIOLATION_AUDIT_FILE)" --dry-run
.PHONY: dtrack-violation-audit-dry-run

# Usage: make dtrack-violation-audit-import DTRACK_URL=<base-url> DTRACK_TOKEN=<token>
#
## Re-apply the recorded violation analysis decisions (state, suppression, comments)
dtrack-violation-audit-import: dtrack-validate
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/import-violation-audit.py" --export "$(DTRACK_VIOLATION_AUDIT_FILE)"
.PHONY: dtrack-violation-audit-import

# Usage: make dtrack-project-violations DTRACK_URL=<base-url> DTRACK_TOKEN=<token> DTRACK_PROJECT=<name>
#
## Export a single project's policy violations as a JSON report (read-only)
dtrack-project-violations: dtrack-validate
	@if [[ -z "$(DTRACK_PROJECT)" ]]; then \
		echo "error: DTRACK_PROJECT is required (project name)" >&2; \
		exit 1; \
	fi
	DTRACK_URL="$(DTRACK_URL)" DTRACK_TOKEN="$(DTRACK_TOKEN)" \
		python3 "$(DTRACK_TOOLS_DIR)/export-project-violations.py" --project "$(DTRACK_PROJECT)"
.PHONY: dtrack-project-violations

# ─── Secrets Manager ─────────────────────────────────────────────────────────────────────────────

SECRETS_SOPS_IMAGE ?= ghcr.io/getsops/sops:v3.13.3@sha256:857f5a151ac0b2bfc55c1e4e5581d66fb8e268e4d106b38e74191f3bac9d58ea
SECRETS_SOPS_ALIAS ?= docker run --rm --user "$(shell id -u):$(shell id -g)" -e GNUPGHOME=/tmp/.gnupg -v "${PWD}:/workspace" -v "$${HOME}/.gnupg:/tmp/.gnupg" -w /workspace "$(SECRETS_SOPS_IMAGE)"
SECRETS_SOPS_UID ?= sops-$(notdir $(CURDIR))

# Usage: make secrets-gpg-generate SECRETS_SOPS_UID=<uid>
#
## Generate a new GPG key pair for SOPS with the specified UID
secrets-gpg-generate:
	@gpg --batch --quiet --passphrase '' --quick-generate-key "$(SECRETS_SOPS_UID)" ed25519 cert,sign 0
	@NEW_FPR="$$(gpg --list-keys --with-colons "$(SECRETS_SOPS_UID)" | awk -F: '/^fpr:/ {print $$10; exit}')"
	@gpg --batch --quiet --passphrase '' --quick-add-key "$${NEW_FPR}" cv25519 encrypt 0
.PHONY: secrets-gpg-generate

# Usage: make secrets-gpg-export SECRETS_SOPS_UID=<uid>
#
## Export the GPG key pair for SOPS with the specified UID to ASCII files
secrets-gpg-export:
	@if [ -z "$(SECRETS_SOPS_UID)" ]; then \
		echo "usage: make secrets-gpg-export SECRETS_SOPS_UID=<uid>" >&2; \
		exit 1; \
	fi

	@gpg --armor --export "$(SECRETS_SOPS_UID)" > "$(SECRETS_SOPS_UID)-public.asc"
	@gpg --armor --export-secret-keys "$(SECRETS_SOPS_UID)" > "$(SECRETS_SOPS_UID)-private.asc"
.PHONY: secrets-gpg-export

# Usage: make secrets-gpg-import [SECRETS_SOPS_UID=<uid>] <key-files>
#
## Import GPG keys from specified files and if provided set ultimate trust for the SOPS UID
secrets-gpg-import:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make secrets-gpg-import <files>" >&2; \
		exit 1; \
	fi

	# Import keys from specified files
	@for file in $(filter-out $@,$(MAKECMDGOALS)); do \
		if [ -f "$$file" ]; then \
			gpg --import "$$file"; \
		fi; \
	done

	# Set ultimate trust for the SECRETS_SOPS_UID
	@if [ "$(origin SECRETS_SOPS_UID)" = "command line" ] && [ -n "$(SECRETS_SOPS_UID)" ]; then \
		FPR="$$( { gpg --list-keys --with-colons "$(SECRETS_SOPS_UID)" 2>/dev/null || true; } | awk -F: '/^fpr:/ {print $$10; exit}')"; \
		if [ -n "$${FPR}" ]; then \
			echo "$${FPR}:6:" | gpg --import-ownertrust; \
		fi; \
	fi
.PHONY: secrets-gpg-import

# Usage: make secrets-gpg-remove SECRETS_SOPS_UID=<uid>
#
## Remove GPG keys for SOPS with the specified UID (interactive)
secrets-gpg-remove:
	@if ! gpg --list-keys "$(SECRETS_SOPS_UID)" >/dev/null 2>&1; then
		echo "warning: no key found for '$(SECRETS_SOPS_UID)'" >&2
		exit 0
	fi

	# Delete private key first, then public key
	@gpg --yes --delete-secret-keys "$(SECRETS_SOPS_UID)"
	@gpg --yes --delete-keys "$(SECRETS_SOPS_UID)"
.PHONY: secrets-gpg-remove

# Usage: make secrets-gpg-show [SECRETS_SOPS_UID=<uid>]
#
## Show GPG public key information for SOPS UID or list all keys if UID is not set
secrets-gpg-show:
	@if [ "$(origin SECRETS_SOPS_UID)" != "command line" ]; then \
		gpg --list-keys --keyid-format long; \
		exit 0; \
	fi

	@FPR="$$( { gpg --list-keys --with-colons "$(SECRETS_SOPS_UID)" 2>/dev/null || true; } | awk -F: '/^fpr:/ {print $$10; exit}')"; \
	if [ -z "$${FPR}" ]; then \
		echo "error: no fingerprint found for UID '$(SECRETS_SOPS_UID)'" >&2; \
		exit 1; \
	fi; \
	echo -e "UID: $(SECRETS_SOPS_UID)\nFingerprint: $${FPR}"
.PHONY: secrets-gpg-show

# Usage: make secrets-sops-encrypt <files>
#
## Encrypt specified files using SOPS with GPG keys, writing output to <file>.enc
secrets-sops-encrypt:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make secrets-sops-encrypt <files>" >&2; \
		exit 1; \
	fi

	@for file in $(filter-out $@,$(MAKECMDGOALS)); do \
		if [ -f "$$file" ]; then \
			$(SECRETS_SOPS_ALIAS) encrypt --output "$$file.enc" "$$file"; \
		else \
			echo "file not found: $$file" >&2; \
		fi; \
	done
.PHONY: secrets-sops-encrypt

# Usage: make secrets-sops-decrypt <files>
#
## Decrypt specified SOPS-encrypted files (expects <file>.enc), writing output to <file>
secrets-sops-decrypt:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make secrets-sops-decrypt <files>" >&2; \
		exit 1; \
	fi

	@for file in $(filter-out $@,$(MAKECMDGOALS)); do \
		case "$$file" in \
			*.enc) \
				$(SECRETS_SOPS_ALIAS) decrypt --filename-override "$${file%.enc}" --output "$${file%.enc}" "$$file"; \
				;;
			*) \
				$(SECRETS_SOPS_ALIAS) decrypt --in-place "$$file"; \
				;;
		esac; \
	done
.PHONY: secrets-sops-decrypt

# Usage: make secrets-sops-view <file>
#
## View decrypted contents of a SOPS-encrypted file using GPG keys
secrets-sops-view:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make secrets-sops-view <file>" >&2; \
		exit 1; \
	fi

	$(SECRETS_SOPS_ALIAS) decrypt "$(filter-out $@,$(MAKECMDGOALS))"
.PHONY: secrets-sops-view

# ─── Policy Manager ──────────────────────────────────────────────────────────────────────────────

POLICY_CONFTEST_IMAGE ?= docker.io/openpolicyagent/conftest:v0.71.1@sha256:0e77cdf7c1fcde035f3c579e4aaa6664ee2a8be5777eaa9af9f520cdd02280c0
POLICY_CONFTEST_ALIAS := docker run --rm -v "${PWD}:/workspace" -w /workspace "$(POLICY_CONFTEST_IMAGE)"

# Usage: make policy-conftest-test <filepath>
#
## Run Conftest container in REPL (Read-Eval-Print-Loop) to evaluate policies against input data and generate a report
policy-conftest-test:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make policy-conftest-test <filepath>"; \
		exit 1; \
	fi

	@mkdir -p logs/policy

	$(POLICY_CONFTEST_ALIAS) test "$(filter-out $@,$(MAKECMDGOALS))" > logs/policy/conftest-report.json 2>&1
.PHONY: policy-conftest-test

POLICY_REGAL_IMAGE ?= ghcr.io/open-policy-agent/regal:0.43.0@sha256:29460f0ec1340d37f6c0c74bcbd88dd232fd8382c7a2337f0684415bd4c46da1
POLICY_REGAL_ALIAS := docker run --rm --user "$(shell id -u):$(shell id -g)" -v "${PWD}:/workspace" -w /workspace "$(POLICY_REGAL_IMAGE)"

# Usage: make policy-regal-lint <filepath>
#
## Lint Rego policies using Regal and generate a report
policy-regal-lint:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make policy-regal-lint <filepath>"; \
		exit 1; \
	fi

	@mkdir -p logs/policy

	$(POLICY_REGAL_ALIAS) lint "$(filter-out $@,$(MAKECMDGOALS))" --format json > logs/policy/regal.json 2>&1
.PHONY: policy-regal-lint

# ─── SAST Manager ────────────────────────────────────────────────────────────────────────────────

SAST_SEMGREP_IMAGE ?= semgrep/semgrep:1.188.0@sha256:6b9720fe4840fd9469f9189ce61a8cfa5ff6200c786e7ef5a822c3ec58f880c8
SAST_SEMGREP_ALIAS := docker run --rm -v "${PWD}:/workspace" -w /workspace "$(SAST_SEMGREP_IMAGE)"
SAST_SEMGREP_FILES ?= .
SAST_SEMGREP_FILTER = $(if $(strip $(SAST_SEMGREP_FILES)),$(SAST_SEMGREP_FILES),.)

## Scan source code for security issues using Semgrep and generate a report
sast-semgrep-scan:
	@mkdir -p logs/sast

	$(SAST_SEMGREP_ALIAS) semgrep scan --config auto --error --json --output logs/sast/semgrep.json $(SAST_SEMGREP_FILTER) 2> logs/sast/semgrep.log
.PHONY: sast-semgrep-scan

SAST_TRIVY_IMAGE ?= aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36
SAST_TRIVY_ALIAS := docker run --rm -v "${PWD}:/workspace" -w /workspace "$(SAST_TRIVY_IMAGE)"
SAST_TRIVY_FILES ?= .

## Scan Infrastructure-as-Code (IaC) files for misconfigurations using Trivy and generate a report
sast-trivy-misconfig:
	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) config --output logs/sast/trivy-misconfig.json $(SAST_TRIVY_FILES) 2>&1
.PHONY: sast-trivy-misconfig

## Scan local filesystem for vulnerabilities and misconfigurations using Trivy
sast-trivy-fs:
	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) filesystem --output logs/sast/trivy-filesystem.json /workspace 2>&1
.PHONY: sast-trivy-fs

# Usage: make sast-trivy-image <image_name>
#
## Scan a container image for vulnerabilities using Trivy
sast-trivy-image:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-image <image_name>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "${PWD}:/workspace" -w /workspace "$(SAST_TRIVY_IMAGE)" image --output logs/sast/trivy-image.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-image

# Usage: make sast-trivy-image-license <image_name>
#
## Scan a container image for license compliance using Trivy
sast-trivy-image-license:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-image-license <image_name>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) image --scanners license --format table --output logs/sast/trivy-image-license.txt "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-image-license

# Usage: make sast-trivy-repository <repo_url>
#
## Scan a remote repository for vulnerabilities using Trivy
sast-trivy-repository:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-repository <repo_url>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) repository --output logs/sast/trivy-repository.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-repository

# Usage: make sast-trivy-rootfs <path>
#
## Scan a rootfs e.g. `/` for vulnerabilities using Trivy
sast-trivy-rootfs:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-rootfs <path>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) rootfs --output logs/sast/trivy-rootfs.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-rootfs

# Usage: make sast-trivy-sbom-scan <sbom_path>
#
## Scan SBOM for vulnerabilities using Trivy
sast-trivy-sbom-scan:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-sbom-scan <sbom_path>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) sbom --output logs/sast/trivy-sbom.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-sbom-scan

# Usage: make sast-trivy-sbom-cyclonedx-image <image_name>
#
## Generate SBOM in CycloneDX format for a container image using Trivy
sast-trivy-sbom-cyclonedx-image:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-sbom-cyclonedx-image <image_name>"; \
		exit 1; \
	fi

	@mkdir -p logs/sbom

	docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "${PWD}:/workspace" -w /workspace "$(SAST_TRIVY_IMAGE)" image --format cyclonedx --output logs/sbom/sbom-image.cdx.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-sbom-cyclonedx-image

# Usage: make sast-trivy-sbom-cyclonedx-fs <path>
#
## Generate SBOM in CycloneDX format for a file system using Trivy
sast-trivy-sbom-cyclonedx-fs:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-sbom-cyclonedx-fs <path>"; \
		exit 1; \
	fi

	@mkdir -p logs/sbom

	$(SAST_TRIVY_ALIAS) filesystem --format cyclonedx --output logs/sbom/sbom-fs.cdx.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-sbom-cyclonedx-fs

# Usage: make sast-trivy-sbom-license <sbom_path>
#
## Scan SBOM for license compliance using Trivy
sast-trivy-sbom-license:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-sbom-license <sbom_path>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) sbom --scanners license --format table --output logs/sast/trivy-sbom-license.txt "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-sbom-license

# Usage: make sast-trivy-sbom-attestation <intoto_sbom_path>
#
## Scan the verified SBOM attestation using Trivy
sast-trivy-sbom-attestation:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-sbom-attestation <intoto_sbom_path>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) sbom "$(filter-out $@,$(MAKECMDGOALS))"
.PHONY: sast-trivy-sbom-attestation

# Usage: make sast-trivy-vm <vm_image_path>
#
## [EXPERIMENTAL] Scan a virtual machine image using Trivy
sast-trivy-vm:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sast-trivy-vm <vm_image_path>"; \
		exit 1; \
	fi

	@mkdir -p logs/sast

	$(SAST_TRIVY_ALIAS) vm --output logs/sast/trivy-vm.json "$(filter-out $@,$(MAKECMDGOALS))" 2>&1
.PHONY: sast-trivy-vm

# Usage: make sast-trivy-kubernetes [target]
#
## [EXPERIMENTAL] Scan kubernetes cluster using Trivy (default `cluster`)
sast-trivy-kubernetes:
	@echo "Note: This requires KUBECONFIG to be mounted or available to the container. Assuming ~/.kube/config is mounted to /root/.kube/config"

	@mkdir -p logs/sast

	docker run --rm -v "${HOME}/.kube/config:/root/.kube/config" -v "${PWD}:/workspace" -w /workspace "$(SAST_TRIVY_IMAGE)" kubernetes --output logs/sast/trivy-kubernetes.json $(if $(filter-out $@,$(MAKECMDGOALS)),$(filter-out $@,$(MAKECMDGOALS)),cluster) 2>&1
.PHONY: sast-trivy-kubernetes

SAST_TRIVY_KBOM_FILE ?= logs/sbom/kbom.cdx.json

## Generate a CycloneDX KBOM (Kubernetes Bill of Materials) from the selected Kubernetes cluster
sast-trivy-kbom:
	@test -s "$(K8S_KUBECONFIG)" || { \
		echo "error: kubeconfig not found: $(K8S_KUBECONFIG)" >&2; \
		exit 1; \
	}

	@mkdir -p "$(dir $(SAST_TRIVY_KBOM_FILE))"

	docker run --rm --user root --network host --volume /var/run/docker.sock:/var/run/docker.sock --volume "$(CURDIR):/workspace" --workdir /workspace \
		"$(SAST_TRIVY_IMAGE)" k8s --kubeconfig "$(K8S_KUBECONFIG)" --format cyclonedx --output "/workspace/$(SAST_TRIVY_KBOM_FILE)"
.PHONY: sast-trivy-kbom

SAST_IMAGE_GITLEAKS ?= ghcr.io/gitleaks/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f

## Scan git repository history for leaked secrets using Gitleaks and generate a report
sast-gitleaks-detect:
	@mkdir -p logs/sast

	docker run --rm -v "${PWD}:/workspace" -w /workspace "$(SAST_IMAGE_GITLEAKS)" detect --redact --source /workspace --report-format json --report-path logs/sast/gitleaks-detect.json 2>&1
.PHONY: sast-gitleaks-detect

## Scan staged git changes for leaked secrets using Gitleaks and generate a report
sast-gitleaks-staged:
	@mkdir -p logs/sast

	docker run --rm -v "${PWD}:/workspace" -w /workspace "$(SAST_IMAGE_GITLEAKS)" protect --redact --staged --source /workspace --report-format json --report-path logs/sast/gitleaks-protect.json 2>&1
.PHONY: sast-gitleaks-staged

SAST_IMAGE_TRUFFLEHOG ?= trufflesecurity/trufflehog:3.100.1@sha256:9c7a8325d43a4af2960d3f21d61a08981d8a1bf0542e007efa2e47097e386452

## Scan local filesystem for leaked secrets using TruffleHog and generate a report
sast-trufflehog-fs:
	@mkdir -p logs/sast

	docker run --rm -v "${PWD}:/workspace" -w /workspace "$(SAST_IMAGE_TRUFFLEHOG)" filesystem . --no-update --json > logs/sast/trufflehog-filesystem.json 2> logs/sast/trufflehog-filesystem.log
.PHONY: sast-trufflehog-fs

## Scan git repository history for leaked secrets using TruffleHog and generate a report
sast-trufflehog-git:
	@mkdir -p logs/sast

	docker run --rm -v "${PWD}:/workspace" -w /workspace "$(SAST_IMAGE_TRUFFLEHOG)" git file:///workspace --no-update --json > logs/sast/trufflehog-git.json 2> logs/sast/trufflehog-git.log
.PHONY: sast-trufflehog-git

# ─── Software Supply Chain Security (SSCS) ───────────────────────────────────────────────────────

SSCS_COSIGN_IMAGE ?= ghcr.io/sigstore/cosign/cosign:v3.1.6@sha256:7d08ec40d6f6fd9ced81a498c367ee6d4dd90d73218f58a791f78661bdbef769

# OCI registry for cosign sign/verify and docker push (environment-aware).
# All environments use the Container Registry (public CA — no self-signed
# cert, no local proxy mapping). Authenticate with `docker login <host>`.
#   dev/stage: github.com
#   prod:      github.com
# Defined before SSCS_COSIGN_ADD_HOSTS / SSCS_COSIGN_ALIAS (:= immediate expansion).
ifeq ($(K8S_ENV),prod)
	SSCS_REGISTRY_HOST ?= github.com
else
	SSCS_REGISTRY_HOST ?= github.com
endif
# Container Registry credentials (supply via the environment).
SSCS_REGISTRY_USER ?= $(GITHUB_REGISTRY_USER)
SSCS_REGISTRY_PASSWORD ?= $(GITHUB_REGISTRY_PASSWORD)

# --network host: cosign must reach the self-hosted Sigstore endpoints
# (fulcio.localhost / rekor.localhost) by name.
# --add-host: *.localhost does not resolve inside containers (WSL2-only DNS), so
# map the hostnames to the local proxy that fronts the Kind cluster. The registry
# is a public hostname and needs no mapping.
SSCS_COSIGN_ADD_HOSTS ?= --add-host fulcio.localhost:127.0.0.1 --add-host rekor.localhost:127.0.0.1
# Self-signed ingress certificates (fulcio.localhost + rekor.localhost) that cosign
# must trust to reach the self-hosted endpoints over TLS. Built from
# clusters/<env>/secrets/.
SSCS_COSIGN_TRUST_BUNDLE ?= logs/sscs/sigstore-ingress-ca.pem
# Pass the TLS trust bundle into the cosign container (mounted at /workspace).
# Go falls back to the system roots if the file is absent, so this is safe for
# all cosign targets (key-based flows included).
SSCS_COSIGN_TLS_ENV ?= -e SSL_CERT_FILE=/workspace/$(SSCS_COSIGN_TRUST_BUNDLE)
# Run as the host user so cosign can write artifacts (signing config, bundles)
# into the workspace; the image's default nonroot user cannot.
SSCS_COSIGN_ALIAS := docker run --rm --user "$(shell id -u):$(shell id -g)" --network host $(SSCS_COSIGN_ADD_HOSTS) $(SSCS_COSIGN_TLS_ENV) -v "${PWD}:/workspace" -w /workspace "$(SSCS_COSIGN_IMAGE)"
# Self-hosted Sigstore endpoints (see infrastructure/services/sigstore).
SSCS_FULCIO_URL ?= https://fulcio.localhost
SSCS_REKOR_URL ?= https://rekor.localhost
# Kubernetes ServiceAccount identity for Fulcio (see infrastructure/services/sigstore/base/serviceaccount.yaml).
# Fulcio's default config trusts Kubernetes SA tokens, so a minted token is a valid signing identity.
SSCS_COSIGN_SA ?= cosign-dev
SSCS_COSIGN_SA_NAMESPACE ?= fulcio-system
# Fulcio CA chain secret (key `cert`) created by the chart's createcerts Job; used to verify signatures.
SSCS_FULCIO_CA_SECRET ?= fulcio-server-secret
SSCS_FULCIO_CA_NAMESPACE ?= fulcio-system
SSCS_COSIGN_CA_FILE ?= logs/sscs/fulcio-ca.pem
# CT-log (ctlog) public key secret, used to build the TrustedRoot for verification.
SSCS_CTLOG_PUBLIC_KEY_SECRET ?= ctlog-public-key
SSCS_CTLOG_NAMESPACE ?= ctlog-system
# Sigstore TrustedRoot JSON bundling the self-hosted Fulcio CA, Rekor public key, and CT-log key.
SSCS_COSIGN_TRUSTED_ROOT ?= logs/sscs/trusted-root.json
# Sigstore signing config (cosign 3.x) pointing at the self-hosted Fulcio/Rekor endpoints.
SSCS_COSIGN_SIGNING_CONFIG ?= logs/sscs/signing-config.json
# Fulcio expects identity tokens minted for audience `sigstore`.
SSCS_COSIGN_AUDIENCE ?= sigstore

# kubernetes : sign as a Kubernetes ServiceAccount (the default, original flow).
# github     : sign as a GitHub OAuth application (client_credentials) — non-interactive,
#              CI-friendly. Opt-in: requires a configured GitHub OAuth app (see .env /
#              values-fulcio.yaml) before switching with SSCS_COSIGN_IDENTITY_PROVIDER=github.
SSCS_COSIGN_IDENTITY_PROVIDER ?= kubernetes
# GitHub OIDC provider. The issuer is the GitHub instance (NOT the container
# registry host). Fulcio must trust this issuer (see overlays/<env>/values-fulcio.yaml).
ifeq ($(K8S_ENV),prod)
	SSCS_GITHUB_OIDC_ISSUER ?= https://github.com
	SSCS_GITHUB_OIDC_DOMAIN ?= github.com
else
	SSCS_GITHUB_OIDC_ISSUER ?= https://github.com
	SSCS_GITHUB_OIDC_DOMAIN ?= github.com
endif
# GitHub OAuth application credentials (supply via the environment / .env).
SSCS_GITHUB_OIDC_CLIENT_ID ?= $(GITHUB_OIDC_CLIENT_ID)
SSCS_GITHUB_OIDC_CLIENT_SECRET ?= $(GITHUB_OIDC_CLIENT_SECRET)
# Resolve the active OIDC issuer, signing-config operator, and verify-time
# certificate identity based on the selected provider.
ifeq ($(SSCS_COSIGN_IDENTITY_PROVIDER),github)
	SSCS_COSIGN_OIDC_ISSUER ?= $(SSCS_GITHUB_OIDC_ISSUER)
	SSCS_COSIGN_OIDC_OPERATOR ?= oidc
	# Fulcio's `username` issuer type embeds the certificate SAN as
	# `<sub>!<SubjectDomain>` (OtherName). cosign's --certificate-identity must match
	# that SAN exactly. The `sub` is the GitHub application's numeric ID (read it from
	# the minted token: `make sscs-cosign-github-token` then decode the JWT `sub`).
	SSCS_COSIGN_IDENTITY ?= $(GITHUB_OIDC_IDENTITY)!$(SSCS_GITHUB_OIDC_DOMAIN)
else
	SSCS_COSIGN_OIDC_ISSUER ?= https://kubernetes.default.svc.cluster.local
	SSCS_COSIGN_OIDC_OPERATOR ?= kubernetes
	SSCS_COSIGN_IDENTITY = https://kubernetes.io/namespaces/$(SSCS_COSIGN_SA_NAMESPACE)/serviceaccounts/$(SSCS_COSIGN_SA)
endif
# Image reference to sign/verify (tag or digest), passed as IMAGE=<ref>.
# A variable (not a positional arg) so make exits 0 on success.
SSCS_COSIGN_IMAGE_REF ?= $(IMAGE)

# Predicate type for `cosign attest`. NOTE the cosign type names:
#   slsaprovenance1  -> SLSA v1 (https://slsa.dev/provenance/v1)   [default, modern]
#   slsaprovenance   -> SLSA v0.2 (https://slsa.dev/provenance/v0.2)
# The --predicate file must contain the PROVENANCE PREDICATE OBJECT ONLY (not a full
# in-toto statement) — cosign builds the statement (subject + predicateType) itself.
SSCS_SLSA_TYPE ?= slsaprovenance1
# SLSA provenance predicate (the predicate object). Generated by sscs-cosign-slsa-provenance or
# supplied by a real builder (e.g. GitHub CI attestation) via SSCS_SLSA_PREDICATE=<file>.
SSCS_SLSA_PREDICATE ?= logs/sscs/slsa-provenance.json
# The builder identity recorded in the provenance (defaults to the active signing identity).
SSCS_SLSA_BUILDER ?= $(SSCS_COSIGN_IDENTITY)

# ─── HSM (PKCS#11) key-based signing ────────────────────────────────────────────────────────────

# cosign built with the `pkcs11key` tag + SoftHSM2/opensc (see container/softhsm/Dockerfile).
# The official ghcr.io/sigstore/cosign image is distroless and NOT built with the pkcs11key tag,
# so a custom image is required for HSM-backed (PKCS#11) blob signing/verification.
SSCS_HSM_IMAGE ?= sscs-cosign-softhsm:dev
# SoftHSM token directory (host). Bind-mounted into the container so the token and its
# non-exportable private key persist across runs. Gitignored (.local/).
SSCS_HSM_TOKEN_DIR ?= .local/sscs/softhsm/tokens
# In-container paths (fixed by container/softhsm/Dockerfile).
SSCS_HSM_MODULE ?= /usr/lib/softhsm/libsofthsm2.so
SSCS_HSM_TOKEN_DIR_CONTAINER ?= /var/lib/softhsm/tokens
# Token / key identifiers.
SSCS_HSM_TOKEN_LABEL ?= sscs-token
SSCS_HSM_KEY_LABEL ?= sscs-release-key
# Key type for keypairgen. EC P-256 matches cosign's default ecdsa-sha2-256-nistp256.
SSCS_HSM_KEY_TYPE ?= EC:prime256v1
# PIN: supply via the environment / .env (SSCS_HSM_PIN). Never hardcode it.
SSCS_HSM_PIN ?=
# Exported public key (distributed with the artifact for offline device verification).
SSCS_HSM_PUBLIC_KEY ?= logs/sscs/hsm-public-key.pub
# PKCS#11 URI cosign uses to locate the signing key. cosign's URI format puts
# module-path in the QUERY string (after ?), and uses the TOKEN LABEL (not slot-id)
# because SoftHSM assigns slot IDs dynamically (by token serial), so a fixed
# slot-id is not stable across runs.
SSCS_HSM_PKCS11_URI ?= pkcs11:token=$(SSCS_HSM_TOKEN_LABEL);object=$(SSCS_HSM_KEY_LABEL)?module-path=$(SSCS_HSM_MODULE)

# ─── HSM in-cluster (Kubernetes) signing ────────────────────────────────────────────────────────

# The in-cluster flow runs the same cosign+SoftHSM image inside the cluster (namespace
# hsm-system) against a SoftHSM token on a PVC, driven by ephemeral Jobs. It is the
# in-cluster counterpart of the host-based sscs-hsm-* targets above and reuses the same
# image, PKCS#11 identifiers, and offline cosign flags. The keyless stack is untouched.
#
# The signer image is pushed to the Container Registry (sscs-hsm-image-push) and
# pulled in-cluster via the registry-pull imagePullSecret (copied into hsm-system by
# sscs-hsm-cluster-deploy). The PIN is read from the local .env (SSCS_HSM_PIN) and written
# to the hsm-pin Secret by sscs-hsm-cluster-deploy.
SSCS_HSM_IMAGE_REPO ?= $(SSCS_REGISTRY_HOST)/development-environment/ci-cd/manager/sscs-cosign-softhsm
SSCS_HSM_IMAGE_TAG ?= dev
SSCS_HSM_CLUSTER_IMAGE ?= $(SSCS_HSM_IMAGE_REPO):$(SSCS_HSM_IMAGE_TAG)
SSCS_HSM_NAMESPACE ?= hsm-system
SSCS_HSM_PULL_SECRET ?= registry-pull
SSCS_HSM_PULL_SECRET_SOURCE_NAMESPACE ?= sigstore-registry
SSCS_HSM_SERVICE_DIR ?= infrastructure/services/hsm

# ─── HSM artifact I/O (GitHub generic package registry) ────────────────────────────────────────
# The in-cluster signing/ceremony Jobs do their own artifact I/O against the GitHub generic
# package registry (the single distribution point for the firmware BIN + signature bundle +
# pinned public key): the signing Job fetches the blob, signs it, and pushes the bundle back;
# the ceremony Job pushes the public key. No kubectl cp — the Jobs are self-contained, which
# is what makes the flow CI/CD-ready (see .github/actions/hsm-signing.yml).
#
# SSCS_HSM_PACKAGE_URL is the base URL up to (not including) the filename:
#   <base>/<filename>            -> the artifact
#   <base>/<filename>.hsm.sigbundle -> the HSM signature bundle
#   <base>/hsm-public-key.pub    -> the pinned public key
# The project path is URL-encoded (development-environment%2Fci-cd%2Fmanager); a numeric
# project ID may be substituted if the path form is fragile.
ifeq ($(K8S_ENV),prod)
	SSCS_HSM_GITHUB_HOST ?= https://github.com
else
	SSCS_HSM_GITHUB_HOST ?= https://github.com
endif
# Firmware package version (generic package registry path segment). Override to
# release a new version, e.g. FIRMWARE_VERSION=1.0.1 (kept in sync with the
# FIRMWARE_VERSION variable in CI/CD).
FIRMWARE_VERSION ?= 1.0.8
SSCS_HSM_PACKAGE_URL ?= $(SSCS_HSM_GITHUB_HOST)/api/v4/projects/development-environment%2Fci-cd%2Fmanager/packages/generic/firmware/$(FIRMWARE_VERSION)
# Package-registry credentials (defaults to the GitHub registry credentials). Written to
# the hsm-registry Secret by sscs-hsm-cluster-deploy; the Jobs use them for basic auth.
HSM_REGISTRY_USER ?= $(GITHUB_REGISTRY_USER)
HSM_REGISTRY_PASSWORD ?= $(HSM_SIGNING_TOKEN)
SSCS_HSM_REGISTRY_USER ?= $(HSM_REGISTRY_USER)
SSCS_HSM_REGISTRY_PASSWORD ?= $(HSM_REGISTRY_PASSWORD)

# Run cosign/softhsm as the host user so the token dir + workspace are writable.
# No --network host / --add-host / TLS: the HSM flow is fully offline.
#   COSIGN_PKCS11_PIN  cosign's PIN mechanism (sign/verify). opensc's pkcs11-tool
#                      (setup/public-key) does NOT read it — those targets pass the
#                      PIN via --pin "$$COSIGN_PKCS11_PIN" (this opensc build has no
#                      --pin-file).
#   HOME=/workspace    cosign's TUF client initialises a cache under $HOME even for
#                      offline ops; the image's default HOME=/ is not writable by the
#                      host user (else "mkdir /.sigstore: permission denied").
#   SOFTHSM2_CONF      points SoftHSM at the in-container config (token dir).
SSCS_HSM_ALIAS := docker run --rm --user "$(shell id -u):$(shell id -g)" -e HOME=/workspace -e COSIGN_PKCS11_PIN="$(SSCS_HSM_PIN)" -e SOFTHSM2_CONF=/etc/softhsm/softhsm2.conf -v "$(abspath $(SSCS_HSM_TOKEN_DIR)):$(SSCS_HSM_TOKEN_DIR_CONTAINER)" -v "${PWD}:/workspace" -w /workspace "$(SSCS_HSM_IMAGE)"

## Generate Cosign key pair
sscs-cosign-generate-key-pair:
	$(SSCS_COSIGN_ALIAS) generate-key-pair
.PHONY: sscs-cosign-generate-key-pair

# Usage: make sscs-cosign-attest <image_name>
#
## Attest an image with the generated SBOM using Cosign
sscs-cosign-attest:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sscs-cosign-attest <image_name>"; \
		exit 1; \
	fi
	@if [ ! -f cosign.key ]; then \
		echo "Error: cosign.key not found. Run 'make sscs-cosign-generate-key-pair' first."; \
		exit 1; \
	fi
	@if [ ! -f logs/sbom/sbom.cdx.json ]; then \
		echo "Error: logs/sbom/sbom.cdx.json not found. Run 'make sast-trivy-sbom-cyclonedx <image_name>' first."; \
		exit 1; \
	fi

	@mkdir -p logs/sscs

	$(SSCS_COSIGN_ALIAS) attest --key cosign.key --type cyclonedx --predicate logs/sbom/sbom.cdx.json "$(filter-out $@,$(MAKECMDGOALS))" > logs/sscs/cosign-attest.log 2>&1
.PHONY: sscs-cosign-attest

# Usage: make sscs-cosign-verify <image_name>
#
## Verify SBOM attestation for an image using Cosign
sscs-cosign-verify:
	@if [ -z "$(filter-out $@,$(MAKECMDGOALS))" ]; then \
		echo "usage: make sscs-cosign-verify <image_name>"; \
		exit 1; \
	fi
	@if [ ! -f cosign.pub ]; then \
		echo "Error: cosign.pub not found. Run 'make sscs-cosign-generate-key-pair' first."; \
		exit 1; \
	fi

	@mkdir -p logs/sscs

	$(SSCS_COSIGN_ALIAS) verify-attestation --key cosign.pub --type cyclonedx "$(filter-out $@,$(MAKECMDGOALS))" > logs/sbom/sbom.cdx.intoto.jsonl 2> logs/sscs/cosign-verify.log
.PHONY: sscs-cosign-verify

# Usage: make sscs-cosign-token [SSCS_COSIGN_SA=<sa>] [SSCS_COSIGN_SA_NAMESPACE=<ns>]
#
## Mint a short-lived OIDC token for the Kubernetes ServiceAccount identity (default 1h)
sscs-cosign-token:
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" create token "$(SSCS_COSIGN_SA)" -n "$(SSCS_COSIGN_SA_NAMESPACE)" --audience="$(SSCS_COSIGN_AUDIENCE)"
.PHONY: sscs-cosign-token

# Usage: make sscs-cosign-github-token
#
## Mint a short-lived GitHub OIDC identity token (client_credentials, scope=openid)
## for the GitHub OAuth application. Requires GITHUB_OIDC_CLIENT_ID +
## GITHUB_OIDC_CLIENT_SECRET. The token's `sub` claim is the application's
## numeric ID (use it as GITHUB_OIDC_IDENTITY for verify).
sscs-cosign-github-token:
	@if [ -z "$(SSCS_GITHUB_OIDC_CLIENT_ID)" ] || [ -z "$(SSCS_GITHUB_OIDC_CLIENT_SECRET)" ]; then \
		echo "error: GITHUB_OIDC_CLIENT_ID and GITHUB_OIDC_CLIENT_SECRET are required for the github identity provider" >&2; \
		exit 1; \
	fi
	@curl -sS -X POST "$(SSCS_GITHUB_OIDC_ISSUER)/oauth/token" \
		--data-urlencode "grant_type=client_credentials" \
		--data-urlencode "client_id=$(SSCS_GITHUB_OIDC_CLIENT_ID)" \
		--data-urlencode "client_secret=$(SSCS_GITHUB_OIDC_CLIENT_SECRET)" \
		--data-urlencode "scope=openid" \
	| python3 -c "import sys,json; d=json.load(sys.stdin); t=d.get('access_token'); (sys.stderr.write('error: %s\n'%d.get('error_description',d.get('error','unknown'))), sys.exit(1)) if not t else print(t)"
.PHONY: sscs-cosign-github-token

# Usage: make sscs-cosign-trust-bundle
#
## Build the TLS trust bundle (self-signed fulcio.localhost + rekor.localhost certs)
## that cosign uses to reach the self-hosted endpoints over TLS. Requires the
## SOPS-decrypted certs under clusters/<env>/secrets/ (run secrets-sops-decrypt
## first). The registry uses a public CA, so no registry cert is added.
sscs-cosign-trust-bundle:
	@mkdir -p "$(dir $(SSCS_COSIGN_TRUST_BUNDLE))"
	@cat "$(K8S_CLUSTER_PATH)/secrets/fulcio.localhost+1.pem" "$(K8S_CLUSTER_PATH)/secrets/rekor.localhost+1.pem" > "$(SSCS_COSIGN_TRUST_BUNDLE)"
.PHONY: sscs-cosign-trust-bundle

# Usage: make sscs-cosign-trusted-root
#
## Build a Sigstore TrustedRoot JSON for the self-hosted Sigstore stack, bundling
## the Fulcio CA, the Rekor public key, and the CT-log (ctlog) public key. cosign
## 3.x verify requires this (the new bundle format rejects --certificate-chain).
sscs-cosign-trusted-root:
	@mkdir -p "$(dir $(SSCS_COSIGN_TRUSTED_ROOT))"
	@tmp="$$(mktemp -d)"; trap 'rm -rf "$$tmp"' EXIT
	kubectl --kubeconfig "$(K8S_KUBECONFIG)" get secret "$(SSCS_FULCIO_CA_SECRET)" -n "$(SSCS_FULCIO_CA_NAMESPACE)" -o jsonpath='{.data.cert}' | base64 -d > "$$tmp/fulcio.pem"
	openssl x509 -in "$$tmp/fulcio.pem" -outform DER | base64 -w0 > "$$tmp/fulcio.b64"
	curl -sk "$(SSCS_REKOR_URL)/api/v1/log/publicKey" > "$$tmp/rekor.pem"
	openssl pkey -pubin -in "$$tmp/rekor.pem" -outform DER | base64 -w0 > "$$tmp/rekor.b64"
	kubectl --kubeconfig "$(K8S_KUBECONFIG)" get secret "$(SSCS_CTLOG_PUBLIC_KEY_SECRET)" -n "$(SSCS_CTLOG_NAMESPACE)" -o jsonpath='{.data.public}' | base64 -d > "$$tmp/tlog.pem"
	openssl pkey -pubin -in "$$tmp/tlog.pem" -outform DER | base64 -w0 > "$$tmp/tlog.b64"
	python3 -c 'import sys,hashlib,base64,json,os; tmp=sys.argv[1]; fu=sys.argv[2]; re=sys.argv[3]; out=sys.argv[4]; b=lambda n: open(os.path.join(tmp,n)).read().strip(); k=lambda x: base64.b64encode(hashlib.sha256(base64.b64decode(x)).digest()).decode(); f,r,t=b("fulcio.b64"),b("rekor.b64"),b("tlog.b64"); tr={"mediaType":"application/vnd.dev.sigstore.trustedroot+json;version=0.1","tlogs":[{"baseUrl":re,"hashAlgorithm":"SHA2_256","publicKey":{"rawBytes":r,"keyDetails":"PKIX_ECDSA_P256_SHA_256","validFor":{"start":"2020-01-01T00:00:00.000Z"}},"logId":{"keyId":k(r)}}],"certificateAuthorities":[{"subject":{"organization":"Linux Foundation","commonName":"fulcio-ca"},"uri":fu,"certChain":{"certificates":[{"rawBytes":f}]},"validFor":{"start":"2020-01-01T00:00:00.000Z"}}],"ctlogs":[{"baseUrl":fu,"hashAlgorithm":"SHA2_256","publicKey":{"rawBytes":t,"keyDetails":"PKIX_ECDSA_P256_SHA_256","validFor":{"start":"2020-01-01T00:00:00.000Z"}},"logId":{"keyId":k(t)}}]}; open(out,"w").write(json.dumps(tr,indent=2))' "$$tmp" "$(SSCS_FULCIO_URL)" "$(SSCS_REKOR_URL)" "$(SSCS_COSIGN_TRUSTED_ROOT)"
.PHONY: sscs-cosign-trusted-root

# Usage: make sscs-cosign-signing-config
#
## Create a Sigstore signing config (cosign 3.x) pointing at the self-hosted
## Fulcio/Rekor endpoints and the cluster's OIDC issuer. cosign 3.x sign no
## longer accepts --fulcio-url/--rekor-url; the endpoints come from this file.
sscs-cosign-signing-config:
	@mkdir -p "$(dir $(SSCS_COSIGN_SIGNING_CONFIG))"

	$(SSCS_COSIGN_ALIAS) signing-config create \
		--no-default-fulcio --no-default-rekor --no-default-oidc \
		--fulcio="url=$(SSCS_FULCIO_URL),api-version=1,start-time=2020-01-01T00:00:00Z,operator=self-hosted" \
		--rekor="url=$(SSCS_REKOR_URL),api-version=1,start-time=2020-01-01T00:00:00Z,operator=self-hosted" \
		--rekor-config="ANY" \
		--oidc-provider="url=$(SSCS_COSIGN_OIDC_ISSUER),api-version=1,start-time=2020-01-01T00:00:00Z,operator=$(SSCS_COSIGN_OIDC_OPERATOR)" \
		--out "/workspace/$(SSCS_COSIGN_SIGNING_CONFIG)"
.PHONY: sscs-cosign-signing-config

# Usage: make sscs-cosign-sign IMAGE=<image_name>
#
## Sign an image against the self-hosted Fulcio/Rekor endpoints. The OIDC
## identity comes from SSCS_COSIGN_IDENTITY_PROVIDER (default `kubernetes`):
##   kubernetes -> mints a Kubernetes ServiceAccount token (audience `sigstore`)
##   github     -> mints a GitHub client_credentials token (scope=openid)
## Pass COSIGN_TOKEN=<token> to reuse an existing identity token.
##
## cosign 3.x notes:
##   --signing-config  endpoints (Fulcio/Rekor/OIDC) come from the signing config,
##                     not from --fulcio-url/--rekor-url (removed in 3.x)
##   --trusted-root    verifies the signature against the self-hosted root after
##                     signing (SCT + Rekor inclusion), instead of the public root
##   --yes             auto-accept the Rekor immutable-record consent prompt
sscs-cosign-sign: sscs-cosign-trust-bundle sscs-cosign-signing-config sscs-cosign-trusted-root
	@if [ -z "$(SSCS_COSIGN_IMAGE_REF)" ]; then \
		echo "usage: make sscs-cosign-sign IMAGE=<image_name>"; \
		exit 1; \
	fi
	@if [ -z "$${COSIGN_TOKEN:-}" ]; then \
		if [ "$(SSCS_COSIGN_IDENTITY_PROVIDER)" = "github" ]; then \
			COSIGN_TOKEN=$$(make -s sscs-cosign-github-token); \
		else \
			COSIGN_TOKEN=$$(kubectl --kubeconfig "$(K8S_KUBECONFIG)" create token "$(SSCS_COSIGN_SA)" -n "$(SSCS_COSIGN_SA_NAMESPACE)" --audience="$(SSCS_COSIGN_AUDIENCE)"); \
		fi; \
	fi

	@mkdir -p logs/sscs

	$(SSCS_COSIGN_ALIAS) sign \
		--yes \
		--registry-username "$(SSCS_REGISTRY_USER)" \
		--registry-password "$(SSCS_REGISTRY_PASSWORD)" \
		--signing-config "/workspace/$(SSCS_COSIGN_SIGNING_CONFIG)" \
		--trusted-root "/workspace/$(SSCS_COSIGN_TRUSTED_ROOT)" \
		--identity-token "$$COSIGN_TOKEN" \
		"$(SSCS_COSIGN_IMAGE_REF)" > logs/sscs/cosign-sign.log 2>&1
.PHONY: sscs-cosign-sign

# Usage: make sscs-cosign-verify-image IMAGE=<image_name>
#
## Verify an image signature against the self-hosted Rekor transparency log,
## trusting the self-hosted Sigstore root (Fulcio CA + Rekor + CT-log keys) and
## asserting the signing ServiceAccount identity.
sscs-cosign-verify-image: sscs-cosign-trust-bundle sscs-cosign-trusted-root
	@if [ -z "$(SSCS_COSIGN_IMAGE_REF)" ]; then \
		echo "usage: make sscs-cosign-verify-image IMAGE=<image_name>"; \
		exit 1; \
	fi
	@if [ "$(SSCS_COSIGN_IDENTITY_PROVIDER)" = "github" ] && [ -z "$(SSCS_COSIGN_IDENTITY)" ]; then \
		echo "error: GITHUB_OIDC_IDENTITY is required for the github identity provider (the application's numeric sub claim)" >&2; \
		exit 1; \
	fi

	@mkdir -p logs/sscs

	$(SSCS_COSIGN_ALIAS) verify \
		--registry-username "$(SSCS_REGISTRY_USER)" \
		--registry-password "$(SSCS_REGISTRY_PASSWORD)" \
		--trusted-root "/workspace/$(SSCS_COSIGN_TRUSTED_ROOT)" \
		--certificate-identity "$(SSCS_COSIGN_IDENTITY)" \
		--certificate-oidc-issuer "$(SSCS_COSIGN_OIDC_ISSUER)" \
		"$(SSCS_COSIGN_IMAGE_REF)" > logs/sscs/cosign-verify-image.json 2> logs/sscs/cosign-verify-image.log
.PHONY: sscs-cosign-verify-image

# Usage: make sscs-cosign-verify-blob BLOB=<file> [BUNDLE=<file>] [REMOTE=1]
#
## Verify a keyless (OIDC) blob signature against the self-hosted Rekor
## transparency log, trusting the self-hosted Sigstore root (Fulcio CA + Rekor +
## CT-log keys) and asserting the signing identity (same model as
## sscs-cosign-verify-image, but for a blob + sigbundle instead of an image).
##
## Local mode (default): BLOB is a local file; the bundle defaults to
## logs/sscs/<blob>.keyless.sigbundle (override with BUNDLE=).
##
## Remote mode (REMOTE=1): BLOB is the FILENAME in the GitHub generic package
## registry (SSCS_HSM_PACKAGE_URL); the blob and (unless BUNDLE= is given) the
## <blob>.keyless.sigbundle are downloaded to logs/sscs/ first, then verified.
## Uses the same registry coordinates/credentials as the HSM flow
## (SSCS_HSM_REGISTRY_USER/PASSWORD).
##
## Unlike the HSM blob flow, the keyless bundle carries tlog entries, so no
## --insecure-ignore-tlog is needed.
sscs-cosign-verify-blob: sscs-cosign-trust-bundle sscs-cosign-trusted-root
	@if [ -z "$(BLOB)" ]; then \
		echo "usage: make sscs-cosign-verify-blob BLOB=<file> [BUNDLE=<file>] [REMOTE=1]"; \
		exit 1; \
	fi
	@if [ "$(SSCS_COSIGN_IDENTITY_PROVIDER)" = "github" ] && [ -z "$(SSCS_COSIGN_IDENTITY)" ]; then \
		echo "error: GITHUB_OIDC_IDENTITY is required for the github identity provider (the application's numeric sub claim)" >&2; \
		exit 1; \
	fi
	@mkdir -p logs/sscs; \
	if [ "$(REMOTE)" = "1" ]; then \
		if [ -z "$(SSCS_HSM_REGISTRY_USER)" ] || [ -z "$(SSCS_HSM_REGISTRY_PASSWORD)" ]; then \
			echo "error: SSCS_HSM_REGISTRY_USER/SSCS_HSM_REGISTRY_PASSWORD are required for REMOTE=1" >&2; \
			exit 1; \
		fi; \
		# Always fetch a fresh blob so it matches the (freshly) downloaded bundle; \
		# a stale local copy would otherwise fail verification. \
		verifyblob="logs/sscs/$(BLOB)"; \
		echo "downloading blob -> $$verifyblob"; \
		curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
			"$(SSCS_HSM_PACKAGE_URL)/$(BLOB)" -o "$$verifyblob"; \
		bundle="$(BUNDLE)"; \
		if [ -z "$$bundle" ]; then \
			bundle="logs/sscs/$(BLOB).keyless.sigbundle"; \
			echo "downloading bundle -> $$bundle"; \
			curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
				"$(SSCS_HSM_PACKAGE_URL)/$(BLOB).keyless.sigbundle" -o "$$bundle"; \
		fi; \
	else \
		verifyblob="$(BLOB)"; \
		bundle="$(BUNDLE)"; \
		if [ -z "$$bundle" ]; then bundle="logs/sscs/$$(basename "$(BLOB)").keyless.sigbundle"; fi; \
		if [ ! -f "$$verifyblob" ]; then \
			echo "error: $(BLOB) not found."; \
			exit 1; \
		fi; \
		if [ ! -f "$$bundle" ]; then \
			echo "error: $$bundle not found. Sign it first, or use REMOTE=1 to download from the package registry."; \
			exit 1; \
		fi; \
	fi

	@echo "verifying $$verifyblob (bundle $$bundle, identity $(SSCS_COSIGN_IDENTITY))"; \
	$(SSCS_COSIGN_ALIAS) verify-blob \
		--trusted-root "/workspace/$(SSCS_COSIGN_TRUSTED_ROOT)" \
		--certificate-identity "$(SSCS_COSIGN_IDENTITY)" \
		--certificate-oidc-issuer "$(SSCS_COSIGN_OIDC_ISSUER)" \
		--bundle "/workspace/$$bundle" "/workspace/$$verifyblob" > logs/sscs/cosign-verify-blob.json 2> logs/sscs/cosign-verify-blob.log
.PHONY: sscs-cosign-verify-blob

# Usage: make sscs-cosign-slsa-provenance IMAGE=<image_name>
#
## Generate a minimal SLSA v1 provenance PREDICATE (the object cosign wraps in
## an in-toto statement) for the image. The digest is taken from IMAGE when it
## is a digest ref, otherwise it is resolved via `docker buildx imagetools
## inspect`. The output is the predicate object only (buildDefinition +
## runDetails) — cosign adds the subject and predicateType at attest time.
##
## NOTE: a credible SLSA claim requires the provenance to be generated by the
## actual builder (e.g. GitHub CI attestation inside the pipeline). This target
## produces a structurally valid predicate for local/dev use; for production,
## generate the provenance in the build system and pass it via
## SSCS_SLSA_PREDICATE=<file> to sscs-cosign-attest-slsa.
sscs-cosign-slsa-provenance:
	@if [ -z "$(SSCS_COSIGN_IMAGE_REF)" ]; then \
		echo "usage: make sscs-cosign-slsa-provenance IMAGE=<image_name>"; \
		exit 1; \
	fi
	@mkdir -p "$(dir $(SSCS_SLSA_PREDICATE))"
	@ref="$(SSCS_COSIGN_IMAGE_REF)"; \
	if [[ "$$ref" == *@sha256:* ]]; then \
		digest="$$ref"; \
	else \
		digest="$$(docker buildx imagetools inspect "$$ref" 2>/dev/null | awk '/^(Digest|Manifest):/{print $$2; exit}')"; \
	fi; \
	if [[ -z "$$digest" ]]; then \
		echo "error: could not resolve the image digest for '$$ref'" >&2; \
		exit 1; \
	fi; \
	python3 -c 'import sys,json,uuid; ref,digest,builder,out=sys.argv[1:5]; sha=digest.split("sha256:",1)[-1]; pred={"buildDefinition":{"buildType":"https://github.com/buildtypes/docker-build/v1","externalParameters":{"image":ref},"internalParameters":{},"resolvedDependencies":[]},"runDetails":{"builder":{"id":builder},"metadata":{"invocationId":str(uuid.uuid4())}}}; open(out,"w").write(json.dumps(pred,indent=2)); print("wrote %s (subject %s -> %s)"%(out,ref,digest))' "$$ref" "$$digest" "$(SSCS_SLSA_BUILDER)" "$(SSCS_SLSA_PREDICATE)"
.PHONY: sscs-cosign-slsa-provenance

# Usage: make sscs-cosign-attest-slsa IMAGE=<image_name> [SSCS_SLSA_PREDICATE=<file>]
#
## Attach a keyless SLSA provenance attestation to an image against the
## self-hosted Fulcio/Rekor endpoints (same identity model as sscs-cosign-sign:
## SSCS_COSIGN_IDENTITY_PROVIDER=kubernetes|github). The predicate is read from
## SSCS_SLSA_PREDICATE (default logs/sscs/slsa-provenance.json); if it does not
## exist yet, it is generated via sscs-cosign-slsa-provenance.
sscs-cosign-attest-slsa: sscs-cosign-trust-bundle sscs-cosign-signing-config sscs-cosign-trusted-root
	@if [ -z "$(SSCS_COSIGN_IMAGE_REF)" ]; then \
		echo "usage: make sscs-cosign-attest-slsa IMAGE=<image_name>"; \
		exit 1; \
	fi
	@if [ ! -f "$(SSCS_SLSA_PREDICATE)" ]; then \
		$(MAKE) sscs-cosign-slsa-provenance; \
	fi
	@if [ -z "$${COSIGN_TOKEN:-}" ]; then \
		if [ "$(SSCS_COSIGN_IDENTITY_PROVIDER)" = "github" ]; then \
			COSIGN_TOKEN=$$(make -s sscs-cosign-github-token); \
		else \
			COSIGN_TOKEN=$$(kubectl --kubeconfig "$(K8S_KUBECONFIG)" create token "$(SSCS_COSIGN_SA)" -n "$(SSCS_COSIGN_SA_NAMESPACE)" --audience="$(SSCS_COSIGN_AUDIENCE)"); \
		fi; \
	fi

	@mkdir -p logs/sscs

	$(SSCS_COSIGN_ALIAS) attest \
		--yes \
		--type "$(SSCS_SLSA_TYPE)" \
		--predicate "/workspace/$(SSCS_SLSA_PREDICATE)" \
		--registry-username "$(SSCS_REGISTRY_USER)" \
		--registry-password "$(SSCS_REGISTRY_PASSWORD)" \
		--signing-config "/workspace/$(SSCS_COSIGN_SIGNING_CONFIG)" \
		--trusted-root "/workspace/$(SSCS_COSIGN_TRUSTED_ROOT)" \
		--identity-token "$$COSIGN_TOKEN" \
		"$(SSCS_COSIGN_IMAGE_REF)" > logs/sscs/cosign-attest-slsa.log 2>&1
.PHONY: sscs-cosign-attest-slsa

# Usage: make sscs-cosign-verify-attestation-slsa IMAGE=<image_name>
#
## Verify the SLSA provenance attestation against the self-hosted Rekor
## transparency log, trusting the self-hosted Sigstore root and asserting the
## signing identity (same model as sscs-cosign-verify-image). Prints the
## verified in-toto statement to logs/sscs/cosign-verify-attestation-slsa.json.
sscs-cosign-verify-attestation-slsa: sscs-cosign-trust-bundle sscs-cosign-trusted-root
	@if [ -z "$(SSCS_COSIGN_IMAGE_REF)" ]; then \
		echo "usage: make sscs-cosign-verify-attestation-slsa IMAGE=<image_name>"; \
		exit 1; \
	fi
	@if [ "$(SSCS_COSIGN_IDENTITY_PROVIDER)" = "github" ] && [ -z "$(SSCS_COSIGN_IDENTITY)" ]; then \
		echo "error: GITHUB_OIDC_IDENTITY is required for the github identity provider (the application's numeric sub claim)" >&2; \
		exit 1; \
	fi

	@mkdir -p logs/sscs

	$(SSCS_COSIGN_ALIAS) verify-attestation \
		--type "$(SSCS_SLSA_TYPE)" \
		--registry-username "$(SSCS_REGISTRY_USER)" \
		--registry-password "$(SSCS_REGISTRY_PASSWORD)" \
		--trusted-root "/workspace/$(SSCS_COSIGN_TRUSTED_ROOT)" \
		--certificate-identity "$(SSCS_COSIGN_IDENTITY)" \
		--certificate-oidc-issuer "$(SSCS_COSIGN_OIDC_ISSUER)" \
		"$(SSCS_COSIGN_IMAGE_REF)" > logs/sscs/cosign-verify-attestation-slsa.json 2> logs/sscs/cosign-verify-attestation-slsa.log
.PHONY: sscs-cosign-verify-attestation-slsa

# ─── HSM (PKCS#11) key-based signing targets ─────────────────────────────────────────────────────
# The HSM flow is fully OFFLINE: no Fulcio/Rekor, no network. The private key lives in the
# SoftHSM token (non-exportable) and cosign signs via PKCS#11. The public key is exported
# once and distributed with the artifact for offline device verification.
#
# Prereqs: SSCS_HSM_PIN set (env/.env), and the cosign+SoftHSM image built
# (make sscs-hsm-image). The token dir (SSCS_HSM_TOKEN_DIR) is gitignored.

# Usage: make sscs-hsm-image
#
## Build the cosign+SoftHSM image (cosign with the pkcs11key tag + SoftHSM2/opensc).
## Required once before any sscs-hsm-* target.
sscs-hsm-image:
	docker build --target runtime-softhsm -t "$(SSCS_HSM_IMAGE)" -f container/softhsm/Dockerfile container/softhsm/
.PHONY: sscs-hsm-image

# Usage: make sscs-hsm-pkcs11-image
#
# NOTE Mount the vendor/production PKCS#11 module into the Job and set SSCS_HSM_MODULE to the in-container module path.
#
## Build the minimal Cosign PKCS#11 signer image without SoftHSM2/OpenSC.
sscs-hsm-pkcs11-image:
	docker build --target runtime-cosign -t "sscs-cosign-pkcs11:dev" -f container/softhsm/Dockerfile container/softhsm/
.PHONY: sscs-hsm-pkcs11-image

# Usage: make sscs-hsm-setup
#
## Initialise the SoftHSM token and generate the release signing key pair inside it
## (idempotent: skips if the token/key already exist). The private key is created
## non-exportable (CKA_PRIVATE + CKA_SENSITIVE) and never leaves the token.
## Requires SSCS_HSM_PIN.
sscs-hsm-setup: sscs-hsm-image
	@if [ -z "$(SSCS_HSM_PIN)" ]; then \
		echo "error: SSCS_HSM_PIN is required (set it in the environment or .env)" >&2; \
		exit 1; \
	fi
	@mkdir -p "$(abspath $(SSCS_HSM_TOKEN_DIR))" logs/sscs
	$(SSCS_HSM_ALIAS) bash -c '\
		set -e; \
		MOD="$(SSCS_HSM_MODULE)"; \
		if ! cosign pkcs11-tool list-tokens --module-path "$$MOD" 2>/dev/null | grep -q "$(SSCS_HSM_TOKEN_LABEL)"; then \
			echo "initialising SoftHSM token $(SSCS_HSM_TOKEN_LABEL)"; \
			softhsm2-util --init-token --free --label "$(SSCS_HSM_TOKEN_LABEL)" --pin "$$COSIGN_PKCS11_PIN" --so-pin "$$COSIGN_PKCS11_PIN"; \
		else \
			echo "token $(SSCS_HSM_TOKEN_LABEL) already present"; \
		fi; \
		if pkcs11-tool --module "$$MOD" --login --login-type user --pin "$$COSIGN_PKCS11_PIN" --list-objects --type privkey --label "$(SSCS_HSM_KEY_LABEL)" 2>/dev/null | grep -q "$(SSCS_HSM_KEY_LABEL)"; then \
			echo "key $(SSCS_HSM_KEY_LABEL) already present"; \
		else \
			echo "generating key pair $(SSCS_HSM_KEY_LABEL) ($(SSCS_HSM_KEY_TYPE))"; \
			pkcs11-tool --module "$$MOD" --login --login-type user --pin "$$COSIGN_PKCS11_PIN" --keypairgen --key-type "$(SSCS_HSM_KEY_TYPE)" --id 01 --label "$(SSCS_HSM_KEY_LABEL)"; \
		fi'
.PHONY: sscs-hsm-setup

# Usage: make sscs-hsm-list-tokens
#
## List the PKCS#11 tokens visible to the SoftHSM module (proves the module + token dir mount).
sscs-hsm-list-tokens: sscs-hsm-image
	$(SSCS_HSM_ALIAS) cosign pkcs11-tool list-tokens --module-path "$(SSCS_HSM_MODULE)"
.PHONY: sscs-hsm-list-tokens

# Usage: make sscs-hsm-list-keys
#
## List the PKCS#11 key objects in the token (requires SSCS_HSM_PIN). Uses opensc's
## pkcs11-tool (cosign's list-keys-uris only accepts a slot-id, which SoftHSM
## assigns dynamically).
sscs-hsm-list-keys: sscs-hsm-image
	@if [ -z "$(SSCS_HSM_PIN)" ]; then \
		echo "error: SSCS_HSM_PIN is required" >&2; \
		exit 1; \
	fi
	$(SSCS_HSM_ALIAS) bash -c 'pkcs11-tool --module "$(SSCS_HSM_MODULE)" --login --login-type user --pin "$$COSIGN_PKCS11_PIN" --list-objects --type privkey --label "$(SSCS_HSM_KEY_LABEL)"'
.PHONY: sscs-hsm-list-keys

# Usage: make sscs-hsm-public-key
#
## Export the release key's PUBLIC key (PEM) to SSCS_HSM_PUBLIC_KEY. This is the key
## distributed with the artifact for offline device verification. The private key is
## never exported (it is non-exportable in the token). The public key's CKA_VALUE is
## already a SubjectPublicKeyInfo DER, so it is read raw and re-encoded to PEM.
sscs-hsm-public-key: sscs-hsm-image
	@if [ -z "$(SSCS_HSM_PIN)" ]; then \
		echo "error: SSCS_HSM_PIN is required" >&2; \
		exit 1; \
	fi
	@mkdir -p "$(dir $(SSCS_HSM_PUBLIC_KEY))"
	$(SSCS_HSM_ALIAS) bash -c '\
		pkcs11-tool --module "$(SSCS_HSM_MODULE)" --login --login-type user --pin "$$COSIGN_PKCS11_PIN" --type pubkey --label "$(SSCS_HSM_KEY_LABEL)" --read-object -o /tmp/spki.der; \
		openssl pkey -pubin -inform DER -in /tmp/spki.der -outform PEM > "/workspace/$(SSCS_HSM_PUBLIC_KEY)"; \
		rm -f /tmp/spki.der'
	@echo "wrote $(SSCS_HSM_PUBLIC_KEY)"
.PHONY: sscs-hsm-public-key

# Usage: make sscs-cosign-sign-blob-hsm BLOB=<file>
#
## Sign a firmware blob with the HSM release key (PKCS#11). Fully offline:
## --use-signing-config=false (no TUF/Sigstore services) + --tlog-upload=false
## (no Rekor). cosign v3.1.4 has no --no-signing-config flag; --use-signing-config
## is the (deprecated) equivalent. Writes the sigstore bundle to
## logs/sscs/<blob>.sigbundle. Requires SSCS_HSM_PIN and a set-up token.
sscs-cosign-sign-blob-hsm: sscs-hsm-image
	@if [ -z "$(BLOB)" ]; then \
		echo "usage: make sscs-cosign-sign-blob-hsm BLOB=<file>"; \
		exit 1; \
	fi
	@if [ ! -f "$(BLOB)" ]; then \
		echo "error: blob '$(BLOB)' not found" >&2; \
		exit 1; \
	fi
	@if [ -z "$(SSCS_HSM_PIN)" ]; then \
		echo "error: SSCS_HSM_PIN is required" >&2; \
		exit 1; \
	fi
	@mkdir -p logs/sscs
	@bundle="logs/sscs/$$(basename "$(BLOB)").sigbundle"; \
	echo "signing $(BLOB) -> $$bundle"; \
	$(SSCS_HSM_ALIAS) cosign sign-blob --yes --use-signing-config=false --tlog-upload=false \
		--key "$(SSCS_HSM_PKCS11_URI)" \
		--bundle "/workspace/$$bundle" "/workspace/$(BLOB)"
.PHONY: sscs-cosign-sign-blob-hsm

# Usage: make sscs-cosign-verify-blob-hsm BLOB=<file> [BUNDLE=<file>]
#
## Verify a firmware blob against the HSM release key's public key (offline).
## Uses the sigstore bundle written by sscs-cosign-sign-blob-hsm (default
## logs/sscs/<blob>.sigbundle; override with BUNDLE= to verify a different blob
## against an existing bundle, e.g. a tamper test). The bundle has no tlog entries
## (signed with --tlog-upload=false), so --insecure-ignore-tlog is required — the
## trust anchor is the pinned public key, not a transparency log.
sscs-cosign-verify-blob-hsm: sscs-hsm-image
	@if [ -z "$(BLOB)" ]; then \
		echo "usage: make sscs-cosign-verify-blob-hsm BLOB=<file> [BUNDLE=<file>]"; \
		exit 1; \
	fi
	@if [ ! -f "$(SSCS_HSM_PUBLIC_KEY)" ]; then \
		echo "error: $(SSCS_HSM_PUBLIC_KEY) not found. Run 'make sscs-hsm-public-key' first." >&2; \
		exit 1; \
	fi
	@bundle="$(BUNDLE)"; \
	if [ -z "$$bundle" ]; then bundle="logs/sscs/$$(basename "$(BLOB)").sigbundle"; fi; \
	if [ ! -f "$$bundle" ]; then \
		echo "error: $$bundle not found. Run 'make sscs-cosign-sign-blob-hsm BLOB=$(BLOB)' first." >&2; \
		exit 1; \
	fi
	@echo "verifying $(BLOB) against $(SSCS_HSM_PUBLIC_KEY) (bundle $$bundle)"; \
	$(SSCS_HSM_ALIAS) cosign verify-blob --insecure-ignore-tlog \
		--key "/workspace/$(SSCS_HSM_PUBLIC_KEY)" \
		--bundle "/workspace/$$bundle" "/workspace/$(BLOB)"
.PHONY: sscs-cosign-verify-blob-hsm

# Usage: make sscs-cosign-verify-combined IMAGE=<image_name> BLOB=<file>
#
## Combined (policy-level AND) verification: the artifact must pass BOTH the keyless
## OIDC image verification (self-hosted Fulcio/Rekor) AND the HSM key-based blob
## verification. Fails if either check fails. The two signatures are cryptographically
## independent; this enforces that both are present and valid.
sscs-cosign-verify-combined: sscs-hsm-image
	@if [ -z "$(SSCS_COSIGN_IMAGE_REF)" ]; then \
		echo "usage: make sscs-cosign-verify-combined IMAGE=<image_name> BLOB=<file>"; \
		exit 1; \
	fi
	@if [ -z "$(BLOB)" ]; then \
		echo "usage: make sscs-cosign-verify-combined IMAGE=<image_name> BLOB=<file>"; \
		exit 1; \
	fi
	@echo "==> [1/2] keyless OIDC image verification"; \
	$(MAKE) sscs-cosign-verify-image IMAGE="$(SSCS_COSIGN_IMAGE_REF)"
	@echo "==> [2/2] HSM key-based blob verification"; \
	$(MAKE) sscs-cosign-verify-blob-hsm BLOB="$(BLOB)"
	@echo "combined verification PASSED (keyless + HSM)"
.PHONY: sscs-cosign-verify-combined

# ─── HSM in-cluster (Kubernetes) signing targets ─────────────────────────────────────────────────
# The in-cluster counterpart of the host-based sscs-hsm-* targets above. The same
# cosign+SoftHSM image runs inside the cluster (namespace hsm-system) against a
# SoftHSM token on a PVC, driven by ephemeral Jobs. The keyless stack is untouched;
# the two flows are bound only by sscs-cosign-verify-combined.
#
# Order: sscs-hsm-image-push -> sscs-hsm-cluster-deploy -> sscs-hsm-cluster-ceremony
#        -> sscs-hsm-registry-upload BLOB=... -> sscs-hsm-cluster-sign BLOB=<filename>
#        -> sscs-hsm-cluster-verify BLOB=<filename>
#
# The ceremony / signing Jobs are Makefile-driven (templates/ in the service dir),
# NOT part of the kustomize render. The render holds only the persistent infra
# (namespace, ServiceAccount, PVC). The Jobs are self-contained: they do their own
# artifact I/O against the GitHub generic package registry (SSCS_HSM_PACKAGE_URL),
# so no kubectl cp is needed — the same Jobs are driven by GitHub CI via
# .github/actions/hsm-signing.yml.

# Usage: make sscs-hsm-image-push
#
## Build (if needed) and push the cosign+SoftHSM image to the GitHub Container
## Registry so the in-cluster signing Jobs can pull it. Logs in with
## SSCS_REGISTRY_USER/PASSWORD when both are set.
sscs-hsm-image-push: sscs-hsm-image
	@docker tag "$(SSCS_HSM_IMAGE)" "$(SSCS_HSM_CLUSTER_IMAGE)"
	@if [ -n "$(SSCS_REGISTRY_USER)" ] && [ -n "$(SSCS_REGISTRY_PASSWORD)" ]; then \
		printf '%s' "$(SSCS_REGISTRY_PASSWORD)" | docker login "$(SSCS_REGISTRY_HOST)" -u "$(SSCS_REGISTRY_USER)" --password-stdin; \
	fi
	@docker push "$(SSCS_HSM_CLUSTER_IMAGE)"
.PHONY: sscs-hsm-image-push

# Usage: make sscs-hsm-cluster-deploy
#
## Deploy the in-cluster HSM signing infrastructure (namespace, ServiceAccount,
## SoftHSM token PVC) and provision its Secrets: copy the registry-pull
## imagePullSecret into hsm-system, create the hsm-pin Secret from the local
## .env (SSCS_HSM_PIN), and create the hsm-registry Secret (package-registry
## credentials for the Jobs' artifact I/O). Requires a running cluster with the
## sigstore-registry namespace and SSCS_HSM_PIN set.
sscs-hsm-cluster-deploy:
	@test -s "$(K8S_KUBECONFIG)" || { echo "error: kubeconfig not found: $(K8S_KUBECONFIG)" >&2; exit 1; }
	@if [ -z "$(SSCS_HSM_PIN)" ]; then echo "error: SSCS_HSM_PIN is required (set it in the environment or .env)" >&2; exit 1; fi
	@echo "applying hsm infrastructure ($(K8S_ENV))"
	$(K8S_TOOLS_ALIAS) kustomize build "$(SSCS_HSM_SERVICE_DIR)/overlays/$(K8S_ENV)" --load-restrictor=LoadRestrictionsNone \
		| kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
	@echo "copying $(SSCS_HSM_PULL_SECRET) into $(SSCS_HSM_NAMESPACE)"
	@dcj="$$(kubectl --kubeconfig "$(K8S_KUBECONFIG)" get secret "$(SSCS_HSM_PULL_SECRET)" -n "$(SSCS_HSM_PULL_SECRET_SOURCE_NAMESPACE)" -o json 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin)['data']['.dockerconfigjson'])" 2>/dev/null || true)"; \
	if [ -z "$$dcj" ]; then echo "error: $(SSCS_HSM_PULL_SECRET) not found in $(SSCS_HSM_PULL_SECRET_SOURCE_NAMESPACE)" >&2; exit 1; fi; \
	kubectl --kubeconfig "$(K8S_KUBECONFIG)" create secret generic "$(SSCS_HSM_PULL_SECRET)" -n "$(SSCS_HSM_NAMESPACE)" --type kubernetes.io/dockerconfigjson --from-literal=".dockerconfigjson=$$(printf '%s' "$$dcj" | base64 -d)" --dry-run=client -o yaml | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
	@echo "creating hsm-pin Secret in $(SSCS_HSM_NAMESPACE)"
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" create secret generic hsm-pin -n "$(SSCS_HSM_NAMESPACE)" --from-literal "pin=$(SSCS_HSM_PIN)" --dry-run=client -o yaml | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
	@if [ -z "$(SSCS_HSM_REGISTRY_USER)" ] || [ -z "$(SSCS_HSM_REGISTRY_PASSWORD)" ]; then echo "error: SSCS_HSM_REGISTRY_USER/SSCS_HSM_REGISTRY_PASSWORD are required (defaults to GITHUB_REGISTRY_USER/GITHUB_REGISTRY_PASSWORD)" >&2; exit 1; fi
	@echo "creating hsm-registry Secret in $(SSCS_HSM_NAMESPACE)"
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" create secret generic hsm-registry -n "$(SSCS_HSM_NAMESPACE)" --from-literal "username=$(SSCS_HSM_REGISTRY_USER)" --from-literal "password=$(SSCS_HSM_REGISTRY_PASSWORD)" --dry-run=client -o yaml | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
.PHONY: sscs-hsm-cluster-deploy

# Usage: make sscs-hsm-cluster-ceremony
#
## Run the one-time HSM key ceremony in-cluster: apply the ceremony Job, wait for
## completion, and capture the release key's public key (PEM) from the Job logs into
## the hsm-public-key Secret and $(SSCS_HSM_PUBLIC_KEY). The Job also pushes the
## public key to the package registry (hsm-public-key.pub). Idempotent — re-running
## detects the existing token/key. Requires sscs-hsm-cluster-deploy + image-push.
sscs-hsm-cluster-ceremony:
	@test -s "$(K8S_KUBECONFIG)" || { echo "error: kubeconfig not found: $(K8S_KUBECONFIG)" >&2; exit 1; }
	@echo "running HSM ceremony in $(SSCS_HSM_NAMESPACE)"
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" delete job hsm-ceremony -n "$(SSCS_HSM_NAMESPACE)" --ignore-not-found
	@sed -e "s|__IMAGE__|$(SSCS_HSM_CLUSTER_IMAGE)|g" \
		-e "s|__NAMESPACE__|$(SSCS_HSM_NAMESPACE)|g" \
		-e "s|__TOKEN_LABEL__|$(SSCS_HSM_TOKEN_LABEL)|g" \
		-e "s|__KEY_LABEL__|$(SSCS_HSM_KEY_LABEL)|g" \
		-e "s|__KEY_TYPE__|$(SSCS_HSM_KEY_TYPE)|g" \
		-e "s|__MODULE__|$(SSCS_HSM_MODULE)|g" \
		-e "s|__TOKEN_DIR__|$(SSCS_HSM_TOKEN_DIR_CONTAINER)|g" \
		-e "s|__PACKAGE_URL__|$(SSCS_HSM_PACKAGE_URL)|g" \
		"$(SSCS_HSM_SERVICE_DIR)/templates/ceremony-job.yaml" | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" wait --for=condition=complete job/hsm-ceremony -n "$(SSCS_HSM_NAMESPACE)" --timeout=300s
	@mkdir -p logs/sscs
	@logs="$$(kubectl --kubeconfig "$(K8S_KUBECONFIG)" logs job/hsm-ceremony -n "$(SSCS_HSM_NAMESPACE)")"; \
	pem="$$(printf '%s\n' "$$logs" | sed -n '/=== SSCS_HSM_PUBLIC_KEY_BEGIN ===/,/=== SSCS_HSM_PUBLIC_KEY_END ===/p' | sed '1d;$$d')"; \
	if [ -z "$$pem" ]; then echo "error: no public key found in ceremony Job logs" >&2; exit 1; fi; \
	printf '%s\n' "$$pem" > "$(SSCS_HSM_PUBLIC_KEY)"; \
	echo "wrote $(SSCS_HSM_PUBLIC_KEY)"; \
	kubectl --kubeconfig "$(K8S_KUBECONFIG)" create secret generic hsm-public-key -n "$(SSCS_HSM_NAMESPACE)" --from-file "public-key=$(SSCS_HSM_PUBLIC_KEY)" --dry-run=client -o yaml | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
.PHONY: sscs-hsm-cluster-ceremony

# Usage: make sscs-hsm-registry-upload BLOB=<local-file>
#
## Upload a firmware blob to the GitHub generic package registry
## ($(SSCS_HSM_PACKAGE_URL)/<basename>) so the in-cluster signing Job can fetch it.
## Uses SSCS_HSM_REGISTRY_USER/PASSWORD (defaults to the GitHub registry credentials).
sscs-hsm-registry-upload:
	@if [ -z "$(BLOB)" ]; then echo "usage: make sscs-hsm-registry-upload BLOB=<local-file>"; exit 1; fi
	@if [ ! -f "$(BLOB)" ]; then echo "error: blob '$(BLOB)' not found" >&2; exit 1; fi
	@if [ -z "$(SSCS_HSM_REGISTRY_USER)" ] || [ -z "$(SSCS_HSM_REGISTRY_PASSWORD)" ]; then echo "error: SSCS_HSM_REGISTRY_USER/SSCS_HSM_REGISTRY_PASSWORD are required" >&2; exit 1; fi
	@blobname="$$(basename "$(BLOB)")"; \
	echo "uploading $(BLOB) -> $(SSCS_HSM_PACKAGE_URL)/$$blobname"; \
	curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
		--upload-file "$(abspath $(BLOB))" "$(SSCS_HSM_PACKAGE_URL)/$$blobname"
	@echo "uploaded"
.PHONY: sscs-hsm-registry-upload

# Usage: make sscs-hsm-cluster-sign BLOB=<registry-filename>
#
## Sign a firmware blob in-cluster with the HSM release key (PKCS#11). BLOB is the
## FILENAME in the package registry (upload it first with sscs-hsm-registry-upload).
## The signing Job is self-contained: it fetches the blob from the registry, signs
## it, and pushes the bundle back — no kubectl cp. The bundle is then downloaded to
## logs/sscs/<blob>.hsm.sigbundle for host-side verification. Requires
## sscs-hsm-cluster-ceremony (token + key) first.
sscs-hsm-cluster-sign:
	@if [ -z "$(BLOB)" ]; then echo "usage: make sscs-hsm-cluster-sign BLOB=<registry-filename>"; exit 1; fi
	@test -s "$(K8S_KUBECONFIG)" || { echo "error: kubeconfig not found: $(K8S_KUBECONFIG)" >&2; exit 1; }
	@blobname="$(BLOB)"; \
	jobname="hsm-sign-$$(printf '%s' "$$blobname" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9' '-' | sed 's/^-*//;s/-*$$//')"; \
	bundle="logs/sscs/$$blobname.hsm.sigbundle"; \
	echo "signing $$blobname in-cluster (job $$jobname)"; \
	mkdir -p logs/sscs; \
	kubectl --kubeconfig "$(K8S_KUBECONFIG)" delete job "$$jobname" -n "$(SSCS_HSM_NAMESPACE)" --ignore-not-found; \
	sed -e "s|__JOB_NAME__|$$jobname|g" \
		-e "s|__BLOB__|$$blobname|g" \
		-e "s|__BUNDLE__|$$blobname.hsm.sigbundle|g" \
		-e "s|__IMAGE__|$(SSCS_HSM_CLUSTER_IMAGE)|g" \
		-e "s|__NAMESPACE__|$(SSCS_HSM_NAMESPACE)|g" \
		-e "s|__TOKEN_LABEL__|$(SSCS_HSM_TOKEN_LABEL)|g" \
		-e "s|__KEY_LABEL__|$(SSCS_HSM_KEY_LABEL)|g" \
		-e "s|__MODULE__|$(SSCS_HSM_MODULE)|g" \
		-e "s|__TOKEN_DIR__|$(SSCS_HSM_TOKEN_DIR_CONTAINER)|g" \
		-e "s|__PACKAGE_URL__|$(SSCS_HSM_PACKAGE_URL)|g" \
		"$(SSCS_HSM_SERVICE_DIR)/templates/signing-job.yaml" | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -; \
	kubectl --kubeconfig "$(K8S_KUBECONFIG)" wait --for=condition=complete job/"$$jobname" -n "$(SSCS_HSM_NAMESPACE)" --timeout=300s; \
	echo "downloading bundle -> $$bundle"; \
	curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
		"$(SSCS_HSM_PACKAGE_URL)/$$blobname.hsm.sigbundle" -o "$$bundle"; \
	echo "wrote $$bundle"
.PHONY: sscs-hsm-cluster-sign

# Usage: make sscs-hsm-cluster-verify BLOB=<registry-filename> [BUNDLE=<file>]
#
## Verify a blob signed in-cluster (sscs-hsm-cluster-sign) against the HSM release
## key's public key. BLOB is the FILENAME in the package registry; the blob and
## (unless BUNDLE= is given) the bundle are downloaded to logs/sscs/ for the
## host-side verification. Delegates to the host-side sscs-cosign-verify-blob-hsm.
## Verification is offline and host-side.
sscs-hsm-cluster-verify:
	@if [ -z "$(BLOB)" ]; then echo "usage: make sscs-hsm-cluster-verify BLOB=<registry-filename> [BUNDLE=<file>]"; exit 1; fi
	@if [ -z "$(SSCS_HSM_REGISTRY_USER)" ] || [ -z "$(SSCS_HSM_REGISTRY_PASSWORD)" ]; then echo "error: SSCS_HSM_REGISTRY_USER/SSCS_HSM_REGISTRY_PASSWORD are required" >&2; exit 1; fi
	@mkdir -p logs/sscs; \
	localblob="logs/sscs/$(BLOB)"; \
	if [ ! -f "$$localblob" ]; then \
		echo "downloading blob -> $$localblob"; \
		curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
			"$(SSCS_HSM_PACKAGE_URL)/$(BLOB)" -o "$$localblob"; \
	fi; \
	bundle="$(BUNDLE)"; \
	if [ -z "$$bundle" ]; then \
		bundle="logs/sscs/$(BLOB).hsm.sigbundle"; \
		if [ ! -f "$$bundle" ]; then \
			echo "downloading bundle -> $$bundle"; \
			curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
				"$(SSCS_HSM_PACKAGE_URL)/$(BLOB).hsm.sigbundle" -o "$$bundle"; \
		fi; \
	fi; \
	if [ ! -f "$(SSCS_HSM_PUBLIC_KEY)" ]; then \
		echo "downloading public key -> $(SSCS_HSM_PUBLIC_KEY)"; \
		curl -fsSL -u "$(SSCS_HSM_REGISTRY_USER):$(SSCS_HSM_REGISTRY_PASSWORD)" \
			"$(SSCS_HSM_PACKAGE_URL)/hsm-public-key.pub" -o "$(SSCS_HSM_PUBLIC_KEY)"; \
	fi; \
	$(MAKE) sscs-cosign-verify-blob-hsm BLOB="$$localblob" BUNDLE="$$bundle"
.PHONY: sscs-hsm-cluster-verify

# Usage: make sscs-hsm-cluster-e2e
#
## Self-contained in-cluster HSM E2E test (NO registry I/O). Applies the hsm-e2e
## Job which: creates a test blob, signs it via PKCS#11, verifies the signature
## (must PASS), tampers with the blob, and re-verifies (must FAIL). The Job exits
## 0 only if the positive control passed and the negative control was rejected.
## Use this to prove the in-cluster signing path works without needing a GitHub
## package-registry token. Requires sscs-hsm-cluster-deploy + image-push +
## sscs-hsm-cluster-ceremony (token + key) first.
sscs-hsm-cluster-e2e:
	@test -s "$(K8S_KUBECONFIG)" || { echo "error: kubeconfig not found: $(K8S_KUBECONFIG)" >&2; exit 1; }
	@echo "running self-contained HSM E2E test in $(SSCS_HSM_NAMESPACE)"
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" delete job hsm-e2e -n "$(SSCS_HSM_NAMESPACE)" --ignore-not-found
	@sed -e "s|__IMAGE__|$(SSCS_HSM_CLUSTER_IMAGE)|g" \
		-e "s|__NAMESPACE__|$(SSCS_HSM_NAMESPACE)|g" \
		-e "s|__TOKEN_LABEL__|$(SSCS_HSM_TOKEN_LABEL)|g" \
		-e "s|__KEY_LABEL__|$(SSCS_HSM_KEY_LABEL)|g" \
		-e "s|__MODULE__|$(SSCS_HSM_MODULE)|g" \
		-e "s|__TOKEN_DIR__|$(SSCS_HSM_TOKEN_DIR_CONTAINER)|g" \
		"$(SSCS_HSM_SERVICE_DIR)/templates/e2e-test-job.yaml" | kubectl apply --kubeconfig "$(K8S_KUBECONFIG)" -f -
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" wait --for=condition=complete job/hsm-e2e -n "$(SSCS_HSM_NAMESPACE)" --timeout=300s
	@echo "=== E2E Job logs ==="
	@kubectl --kubeconfig "$(K8S_KUBECONFIG)" logs job/hsm-e2e -n "$(SSCS_HSM_NAMESPACE)"
	@echo "HSM E2E test PASSED"
.PHONY: sscs-hsm-cluster-e2e

# ─── Container Manager ───────────────────────────────────────────────────────────────────────────

CONTAINER_IMAGE ?= $(notdir $(shell git rev-parse --show-toplevel 2>/dev/null))
CONTAINER_TAG ?= $(or $(shell git tag --sort=-creatordate | head -n 1),latest)
CONTAINER_CONTEXT ?= .
CONTAINER_FILE ?= container/k8s/Dockerfile

# Usage: make container-docker-build [CONTAINER_IMAGE=<name>] [CONTAINER_TAG=<tag>] [CONTAINER_FILE=<file>] [CONTAINER_CONTEXT=<context>]
#
## Build the Docker container image with the specified name, tag, and context
container-docker-build:
	docker build -f "$(CONTAINER_FILE)" -t "$(CONTAINER_IMAGE):$(CONTAINER_TAG)" "$(CONTAINER_CONTEXT)"
.PHONY: container-docker-build

# Usage: make container-docker-push [CONTAINER_IMAGE=<name>] [CONTAINER_TAG=<tag>]
#
## Push the Docker container image to the registry (e.g. github.com)
container-docker-push:
	docker push "$(CONTAINER_IMAGE):$(CONTAINER_TAG)"
.PHONY: container-docker-push

# Usage: make container-docker-run [CONTAINER_IMAGE=<name>] [CONTAINER_TAG=<tag>]
#
## Run the Docker container image with the specified name and tag
container-docker-run:
	docker run --rm "$(CONTAINER_IMAGE):$(CONTAINER_TAG)"
.PHONY: container-docker-run

## Teardown Docker containers and remove all unused images, containers, volumes, and networks
container-docker-teardown:
	# Display Docker disk usage statistics (images, containers, networks, volumes with links and sizes)
	@docker system df -v
	# Remove all unused Docker objects (images, containers, networks)
	@docker system prune -f -a --filter "until=24h"
	# Remove all Docker volumes (unused named `LINKS = 0`, anonymous)
	@docker volume prune -f -a --filter "label!=keep=true"
.PHONY: container-docker-teardown

# ─── Certificate Manager ─────────────────────────────────────────────────────────────────────────

CERT_HOSTNAME ?=
CERT_DIR ?= $(K8S_CLUSTER_PATH)
CERT_DAYS ?= 365

# Usage: make cert-certificate-generate CERT_HOSTNAME=<hostname-or-url> [CERT_DIR=<directory>] [CERT_DAYS=<days>]
#
## Generate a self-signed TLS certificate for a local hostname or URL
cert-certificate-generate:
	@raw_hostname="$(strip $(CERT_HOSTNAME))"
	if [[ -z "$$raw_hostname" ]]; then
		echo "usage: make cert-certificate-generate CERT_HOSTNAME=<hostname-or-url> [CERT_DIR=<directory>] [CERT_DAYS=<days>]" >&2
		exit 1
	fi

	hostname="$$raw_hostname"
	hostname="$${hostname#*://}"
	hostname="$${hostname%%/*}"
	hostname="$${hostname%%\?*}"
	hostname="$${hostname%%\#*}"
	hostname="$${hostname%%:*}"

	if (( $${#hostname} > 253 )) || [[ ! "$$hostname" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$$ ]] || [[ "$$hostname" == *..* ]]; then
		echo "error: invalid hostname derived from '$(CERT_HOSTNAME)': $$hostname" >&2
		exit 1
	fi
	if [[ ! "$(CERT_DAYS)" =~ ^[1-9][0-9]*$$ ]]; then
		echo "error: CERT_DAYS must be a positive integer" >&2
		exit 1
	fi
	if ! command -v openssl >/dev/null 2>&1; then
		echo "error: openssl is required to generate a self-signed certificate" >&2
		exit 1
	fi

	output_dir="$(CERT_DIR)"
	certificate_path="$$output_dir/$$hostname+1.pem"
	private_key_path="$$output_dir/$$hostname+1-key.pem"
	mkdir -p "$$output_dir"

	umask 077
	openssl req \
		-x509 \
		-nodes \
		-newkey rsa:2048 \
		-sha256 \
		-days "$(CERT_DAYS)" \
		-keyout "$$private_key_path" \
		-out "$$certificate_path" \
		-subj "/CN=$$hostname" \
		-addext "subjectAltName=DNS:$$hostname"
	chmod 0644 "$$certificate_path"

	printf 'Generated self-signed certificate for %s\n  certificate: %s\n  private key: %s\n' \
		"$$hostname" "$$certificate_path" "$$private_key_path"
.PHONY: cert-certificate-generate

# ─── CI/CD ───────────────────────────────────────────────────────────────────────────────────────

# TODO Implement local CI/CD pipeline runner
