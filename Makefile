SHELL := /bin/bash
.DEFAULT_GOAL := help

TF_ROOT      := 2_infrastructure/terraform
TF_MODULES   := $(wildcard $(TF_ROOT)/modules/*)
TF_ENVS      := $(wildcard $(TF_ROOT)/environments/*)
NR_TF        := 3_observability/otel-newrelic/alerts/terraform
K8S_DIRS     := 2_infrastructure/k8s/platform 2_infrastructure/k8s/rendered 3_observability/otel-newrelic/manifests
DIAGRAM_DIR  := 1_platform_design/multi-tenant-platform/diagrams
PYTHON       ?= python3
K8S_VERSION  ?= 1.31.0

render: ## Render tenant chart for every tenants/*.yaml (what ArgoCD applies)
	./scripts/render-tenants.sh

.PHONY: render help fmt fmt-check validate lint tflint checkov kubeconform otel-validate docs diagrams ci clean

help: ## Show targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n",$$1,$$2}'

fmt: ## Format all Terraform
	terraform fmt -recursive .

fmt-check: ## Check Terraform formatting (CI)
	terraform fmt -recursive -check -diff .

validate: ## terraform validate every module + environment (no backend, no AWS creds needed)
	@set -e; for d in $(TF_MODULES) $(TF_ENVS) $(NR_TF); do \
	  if grep -q configuration_aliases $$d/versions.tf 2>/dev/null; then \
	    echo "==> skip $$d (needs aliased provider; validated via environments/)"; continue; fi; \
	  echo "==> validate $$d"; \
	  terraform -chdir=$$d init -backend=false -input=false -no-color >/dev/null; \
	  NEW_RELIC_API_KEY=$${NEW_RELIC_API_KEY:-dummy-for-validate} terraform -chdir=$$d validate -no-color; \
	done

tflint: ## Run tflint across modules/environments
	tflint --init --config=$(CURDIR)/.tflint.hcl
	tflint --recursive --config=$(CURDIR)/.tflint.hcl --minimum-failure-severity=warning

CHECKOV_K8S_SKIPS := CKV_K8S_43,CKV_K8S_15,CKV_K8S_11
checkov: render ## Static security scan (Terraform + rendered k8s)
	checkov --config-file .checkov.yaml
	@for d in $(K8S_DIRS); do \
	  echo "==> checkov kubernetes $$d"; \
	  checkov -d $$d --framework kubernetes --compact --quiet --skip-download --skip-check $(CHECKOV_K8S_SKIPS) || exit 1; \
	done

kubeconform: render ## Validate Kubernetes manifests against schemas (CRDs via datree catalog)
	kubeconform -strict -summary -ignore-missing-schemas=false \
	  -kubernetes-version $(K8S_VERSION) \
	  -schema-location default \
	  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
	  -ignore-filename-pattern 'kustomization\.yaml' \
	  $(K8S_DIRS)

otel-validate: ## Validate OTel collector configs (uses docker image if otelcol-contrib absent)
	./scripts/otel-validate.sh

lint: fmt-check tflint checkov kubeconform ## All linters

docs: ## Regenerate terraform-docs for modules (if installed)
	@command -v terraform-docs >/dev/null || { echo "terraform-docs not installed - skipping"; exit 0; }; \
	for d in $(TF_MODULES); do terraform-docs markdown table --output-file README.md --output-mode inject $$d; done

diagrams: ## Render architecture diagrams to PNG (needs graphviz + python 'diagrams')
	cd $(DIAGRAM_DIR) && $(PYTHON) generate.py

ci: fmt-check validate lint ## What CI runs

clean: ## Remove local terraform caches
	find . -type d -name .terraform -prune -exec rm -rf {} +
	find . -name .terraform.lock.hcl -path '*/modules/*' -delete
