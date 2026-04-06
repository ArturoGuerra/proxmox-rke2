SHELL := /usr/bin/env bash
.DEFAULT_GOAL := all

REPO_ROOT       := $(shell pwd)
KUBECONFIG_FILE := $(REPO_ROOT)/kubeconfig.yaml
MANIFESTS_DIR   := $(REPO_ROOT)/ansible/manifests

# ── Targets ───────────────────────────────────────────────────────────────────

.PHONY: all
all: apply bootstrap kubeconfig manifests  ## Full deploy: infra → RKE2 → kubeconfig → manifests

.PHONY: plan
plan:  ## Run tofu plan (no apply)
	@./scripts/apply.sh --plan-only

.PHONY: apply
apply:  ## Provision infrastructure, extract Ansible inventory, and generate HelmChart manifests
	@./scripts/apply.sh

.PHONY: inventory
inventory:  ## Re-extract Ansible inventory from Terraform outputs (without re-applying)
	@./scripts/inventory.sh

.PHONY: bootstrap
bootstrap:  ## Run lablabs.rke2 Ansible role to install and join all nodes
	@./scripts/bootstrap.sh

.PHONY: kubeconfig
kubeconfig:  ## Fetch kubeconfig from first control-plane node → kubeconfig.yaml
	@./scripts/kubeconfig.sh

.PHONY: manifests
manifests:  ## Apply HelmChart CRDs to the cluster (kured)
	@KUBECONFIG=$(KUBECONFIG_FILE) kubectl apply -f $(MANIFESTS_DIR)/

.PHONY: destroy
destroy:  ## Destroy all infrastructure (prompts for confirmation)
	@./scripts/destroy.sh

.PHONY: help
help:  ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nUsage:\n  make \033[36m<target>\033[0m\n\nTargets:\n"} \
	     /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
