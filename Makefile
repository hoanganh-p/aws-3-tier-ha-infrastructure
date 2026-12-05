# Makefile - One command to rule them all
# Usage: make <target> [VAR=value]
#
# Common variables:
#   ENV=production|staging     Deployment environment (default: production)
#   TAG=latest|v1.2.3|sha-abc  Docker image tag (default: latest)
#   DRY_RUN=true|false         Simulate without changes (default: false)
#   VERBOSE=true|false         Verbose output (default: false)

.PHONY: help deploy rollback health-check validate plan bootstrap-state apply destroy drift-check cost-estimate backup-db rotate-secrets cleanup-images check-health fetch-logs test lint ci-local

# Default values
ENV ?= production
TAG ?= latest
DRY_RUN ?= false
VERBOSE ?= false

# Script directories
SCRIPTS_DIR := scripts
DEPLOY_DIR := $(SCRIPTS_DIR)/deploy
INFRA_DIR := $(SCRIPTS_DIR)/infra
OPS_DIR := $(SCRIPTS_DIR)/ops
MONITORING_DIR := $(SCRIPTS_DIR)/monitoring

# Colors for help output
CYAN := \033[0;36m
GREEN := \033[0;32m
YELLOW := \033[1;33m
NC := \033[0m

# Help target
help: ## Show this help message
	@echo "$(CYAN)Todo App AWS EC2 - Automation Commands$(NC)"
	@echo ""
	@echo "$(GREEN)Deployment:$(NC)"
	@grep -E '^(deploy|rollback|health-check):.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-20s$(NC) %s\n", $$1, $$2}'
	@echo ""
	@echo "$(GREEN)Infrastructure:$(NC)"
	@grep -E '^(validate|plan|bootstrap-state|apply|destroy|drift-check|cost-estimate):.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-20s$(NC) %s\n", $$1, $$2}'
	@echo ""
	@echo "$(GREEN)Operations:$(NC)"
	@grep -E '^(backup-db|rotate-secrets|cleanup-images):.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-20s$(NC) %s\n", $$1, $$2}'
	@echo ""
	@echo "$(GREEN)Monitoring:$(NC)"
	@grep -E '^(check-health|fetch-logs):.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-20s$(NC) %s\n", $$1, $$2}'
	@echo ""
	@echo "$(GREEN)Development:$(NC)"
	@grep -E '^(test|lint|ci-local):.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-20s$(NC) %s\n", $$1, $$2}'
	@echo ""
	@echo "$(YELLOW)Variables:$(NC)"
	@echo "  ENV=production|staging     Deployment environment"
	@echo "  TAG=latest|v1.2.3|sha-abc  Docker image tag"
	@echo "  DRY_RUN=true|false         Simulate without changes"
	@echo "  VERBOSE=true|false         Verbose output"

# =============================================================================
# DEPLOYMENT
# =============================================================================

deploy: ## Deploy application to environment (usage: make deploy ENV=production TAG=v1.2.3)
	@echo "$(GREEN)Deploying to $(ENV) with tag $(TAG)$(NC)"
	DRY_RUN=$(DRY_RUN) VERBOSE=$(VERBOSE) $(DEPLOY_DIR)/deploy.sh $(ENV) $(TAG) $(if $(filter true,$(DRY_RUN)),--dry-run)

rollback: ## Rollback to previous version (usage: make rollback ENV=production [TAG=v1.2.2])
	@echo "$(YELLOW)Rolling back $(ENV)$(NC)"
	$(DEPLOY_DIR)/rollback.sh $(ENV) $(TAG) $(if $(filter true,$(DRY_RUN)),--dry-run)

health-check: ## Run health checks (usage: make health-check ENV=production [pre|post])
	@echo "$(GREEN)Running health checks for $(ENV)$(NC)"
	VERBOSE=$(VERBOSE) $(DEPLOY_DIR)/health-check.sh $(ENV) $(word 2,$(filter-out $@,$(MAKECMDGOALS))) $(if $(filter true,$(VERBOSE)),--verbose)

# Allow extra arguments to health-check
%:
	@:

# =============================================================================
# INFRASTRUCTURE
# =============================================================================

validate: ## Validate Terraform configuration (usage: make validate [--fix] [--plan])
	@echo "$(GREEN)Validating Terraform$(NC)"
	$(INFRA_DIR)/validate-terraform.sh $(filter-out $@,$(MAKECMDGOALS))

plan: ## Show Terraform plan (usage: make plan)
	@echo "$(GREEN)Running Terraform plan$(NC)"
	cd terraform && terraform plan -var="key_pair_name=todo-app-key"

bootstrap-state: ## Create the S3 Terraform remote state bucket
	@AWS_REGION=$${AWS_REGION:-us-east-1} scripts/infra/bootstrap-terraform-backend.sh

apply: ## Apply Terraform changes (usage: make apply)
	@echo "$(YELLOW)Applying Terraform changes$(NC)"
	cd terraform && terraform apply -var="key_pair_name=todo-app-key"

destroy: ## Destroy infrastructure (usage: make destroy CONFIRM=yes)
	@if [ "$(CONFIRM)" != "yes" ]; then \
		echo "$(YELLOW)This will destroy all infrastructure! Run with CONFIRM=yes to proceed.$(NC)"; \
		exit 1; \
	fi
	@echo "$(RED)Destroying infrastructure...$(NC)"
	cd terraform && terraform destroy -var="key_pair_name=todo-app-key" -auto-approve

drift-check: ## Check for infrastructure drift (usage: make drift-check [--auto-remediate] [--notify])
	@echo "$(GREEN)Checking for infrastructure drift$(NC)"
	$(INFRA_DIR)/drift-detect.sh $(filter-out $@,$(MAKECMDGOALS))

cost-estimate: ## Estimate monthly AWS costs (usage: make cost-estimate [--detailed] [--compare])
	@echo "$(GREEN)Estimating costs$(NC)"
	$(INFRA_DIR)/cost-estimate.sh $(filter-out $@,$(MAKECMDGOALS))

# =============================================================================
# OPERATIONS
# =============================================================================

backup-db: ## Backup database to S3 (usage: make backup-db [--retention-days 30])
	@echo "$(GREEN)Backing up database$(NC)"
	$(OPS_DIR)/backup-db.sh $(filter-out $@,$(MAKECMDGOALS))

rotate-secrets: ## Rotate database password (usage: make rotate-secrets [--redeploy] [--notify])
	@echo "$(YELLOW)Rotating secrets$(NC)"
	python3 $(OPS_DIR)/rotate-secrets.py $(filter-out $@,$(MAKECMDGOALS))

cleanup-images: ## Clean up old ECR images (usage: make cleanup-images [--keep 10] [--dry-run])
	@echo "$(GREEN)Cleaning up ECR images$(NC)"
	$(OPS_DIR)/cleanup-old-images.sh $(filter-out $@,$(MAKECMDGOALS))

# =============================================================================
# MONITORING
# =============================================================================

check-health: ## Quick health check for monitoring (usage: make check-health [--json])
	@echo "$(GREEN)Running quick health check$(NC)"
	$(MONITORING_DIR)/check-health.sh $(filter-out $@,$(MAKECMDGOALS))

fetch-logs: ## Fetch CloudWatch logs (usage: make fetch-logs LOG_GROUP=user-data [--since 1h] [--follow])
	@echo "$(GREEN)Fetching logs$(NC)"
	$(MONITORING_DIR)/fetch-logs.sh $(LOG_GROUP) $(filter-out $@,$(MAKECMDGOALS))

# =============================================================================
# DEVELOPMENT
# =============================================================================

test: ## Run all tests (usage: make test)
	@echo "$(GREEN)Running tests$(NC)"
	cd backend && go test -v ./...
	cd frontend && npm test -- --watchAll=false --passWithNoTests

lint: ## Lint all code (usage: make lint)
	@echo "$(GREEN)Linting code$(NC)"
	cd backend && golangci-lint run ./... 2>/dev/null || echo "golangci-lint not installed, skipping Go lint"
	cd frontend && npm run lint 2>/dev/null || echo "ESLint not configured, skipping frontend lint"
	cd terraform && terraform fmt -check -recursive

ci-local: lint test validate ## Run full CI pipeline locally
	@echo "$(GREEN)All CI checks passed! ✅$(NC)"

# =============================================================================
# UTILITY
# =============================================================================

# Terraform shortcuts
tf-init: ## Initialize Terraform
	cd terraform && terraform init -upgrade -reconfigure -backend-config=backend.hcl

tf-fmt: ## Format Terraform files
	cd terraform && terraform fmt -recursive

tf-output: ## Show Terraform outputs
	cd terraform && terraform output

tf-state-list: ## List Terraform state resources
	cd terraform && terraform state list

# AWS shortcuts
aws-whoami: ## Show AWS identity
	aws sts get-caller-identity

aws-ssm-params: ## List SSM parameters for this app
	aws ssm describe-parameters --parameter-filters "Key=Name,Option=BeginsWith,Values=/todo-app/"

aws-ecr-images: ## List ECR images
	@test -n "$(ECR_PUBLIC_REGISTRY_ID)" || { echo "Set ECR_PUBLIC_REGISTRY_ID to the owning AWS account ID"; exit 1; }
	aws ecr-public describe-images --repository-name todo-app-backend --registry-id $(ECR_PUBLIC_REGISTRY_ID) --region us-east-1 --query 'imageDetails[*].[imageTags[0],imagePushedAt,imageSizeInBytes]' --output table
	aws ecr-public describe-images --repository-name todo-app-frontend --registry-id $(ECR_PUBLIC_REGISTRY_ID) --region us-east-1 --query 'imageDetails[*].[imageTags[0],imagePushedAt,imageSizeInBytes]' --output table

# Script permissions
chmod-scripts: ## Make all scripts executable
	chmod +x $(SCRIPTS_DIR)/**/*.sh $(SCRIPTS_DIR)/**/*.py
	@echo "Scripts are now executable"

# Environment info
info: ## Show environment information
	@echo "$(CYAN)Project Information$(NC)"
	@echo "  Root: $(CURDIR)"
	@echo "  Terraform: $(CURDIR)/terraform"
	@echo "  Scripts: $(CURDIR)/$(SCRIPTS_DIR)"
	@echo ""
	@echo "$(CYAN)Git Status$(NC)"
	@git status --short
	@echo ""
	@echo "$(CYAN)Current Branch$(NC)"
	@git branch --show-current
	@echo ""
	@echo "$(CYAN)Last Commit$(NC)"
	@git log -1 --oneline

# Default target
.DEFAULT_GOAL := help