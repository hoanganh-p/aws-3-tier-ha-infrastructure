#!/bin/bash
# validate-terraform.sh - Comprehensive Terraform validation for modular architecture
# Usage: ./validate-terraform.sh [--fix] [--plan] [--verbose] [environment]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

FIX=false
RUN_PLAN=false
VERBOSE=false
ENVIRONMENT="production"

for arg in "$@"; do
    case $arg in
        --fix) FIX=true ;;
        --plan) RUN_PLAN=true ;;
        --verbose|-v) VERBOSE=true ;;
        production|development) ENVIRONMENT="$arg" ;;
        --help|-h)
            cat <<EOF
Usage: $0 [options] [environment]

Arguments:
  environment    Environment to validate (production, development) [default: production]

Options:
  --fix         Auto-fix formatting issues (terraform fmt)
  --plan        Run terraform plan after validation
  --verbose, -v Verbose output
  --help, -h    Show this help message

Environment Variables:
  AWS_REGION          AWS region
  TF_VAR_*            Terraform variables (e.g., TF_VAR_key_pair_name)
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"

log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { [[ "$VERBOSE" == "true" ]] && log_debug "$@"; }

VALIDATION_ERRORS=0

run_check() {
    local name="$1"
    shift
    debug "Running: $name"
    if "$@" >/dev/null 2>&1; then
        log "✅ $name"
        return 0
    else
        error "❌ $name"
        ((VALIDATION_ERRORS++))
        return 1
    fi
}

main() {
    log "=========================================="
    log "Terraform Validation - $ENVIRONMENT"
    log "Directory: $TERRAFORM_DIR"
    log "=========================================="

    cd "$TERRAFORM_DIR"

    # Check Terraform version
    local tf_version=$(terraform version -json | jq -r '.terraform_version')
    log "Terraform version: $tf_version"

    # 1. Format check
    log "Checking formatting..."
    if [[ "$FIX" == "true" ]]; then
        terraform fmt -recursive
        log "Formatting fixed"
    else
        if terraform fmt -check -recursive -diff; then
            log "✅ Formatting"
        else
            error "❌ Formatting (run with --fix to auto-fix)"
            ((VALIDATION_ERRORS++))
        fi
    fi

    # 2. Initialize
    log "Initializing..."
    local init_args=(-upgrade -reconfigure)
    if [[ -f backend.hcl ]]; then
        init_args+=(-reconfigure -backend-config=backend.hcl)
    else
        init_args+=(-backend=false)
    fi
    if terraform init "${init_args[@]}" >/dev/null 2>&1; then
        log "✅ Terraform init"
    else
        error "❌ Terraform init failed"
        ((VALIDATION_ERRORS++))
    fi

    # 3. Validate configuration
    log "Validating configuration..."
    if terraform validate; then
        log "✅ Configuration valid"
    else
        error "❌ Configuration invalid"
        ((VALIDATION_ERRORS++))
    fi

    # 4. Check for required providers
    log "Checking providers..."
    if terraform providers >/dev/null 2>&1; then
        log "✅ Providers"
    else
        error "❌ Providers"
        ((VALIDATION_ERRORS++))
    fi

    # 5. Check module structure
    log "Checking module structure..."
    local modules=("vpc" "alb" "asg" "security" "iam" "rds" "s3_cloudfront" "monitoring")
    local missing_modules=0
    for module in "${modules[@]}"; do
        if [[ ! -d "modules/$module" ]]; then
            error "Missing module: modules/$module"
            ((missing_modules++))
        fi
    done
    if [[ $missing_modules -eq 0 ]]; then
        log "✅ All modules present (${#modules[@]})"
    else
        ((VALIDATION_ERRORS++))
    fi

    # 6. Check for deprecated syntax
    log "Checking for deprecated syntax..."
    if grep -r "count.*=" --include="*.tf" modules/ | grep -v "for_each" | grep -v ".terraform" >/dev/null; then
        warn "⚠️  Found 'count' usage in modules - consider 'for_each' for resources"
    else
        log "✅ No deprecated count usage in modules"
    fi

    # 7. Check for hardcoded values
    log "Checking for hardcoded values..."
    local hardcoded=$(grep -r "us-east-1\|262232992721\|j1e7s5i4" --include="*.tf" modules/ | grep -v ".terraform" | grep -v "variable\|output\|default" | wc -l)
    if [[ $hardcoded -gt 0 ]]; then
        warn "⚠️  Found $hardcoded potential hardcoded values in modules (review for variables)"
    else
        log "✅ No obvious hardcoded values in modules"
    fi

    # 8. Check for sensitive data in code
    log "Checking for sensitive data..."
    if grep -ri "password\|secret\|key" --include="*.tf" modules/ | grep -v ".terraform" | grep -v "variable\|output\|ssm\|random" | grep -i "value\|default" >/dev/null; then
        warn "⚠️  Potential sensitive data in module code (review)"
    else
        log "✅ No sensitive data in plain text"
    fi

    # 9. Check root variables.tf
    log "Checking root variables..."
    if [[ -f "variables.tf" ]]; then
        local var_count=$(grep -c '^variable' variables.tf)
        log "✅ Root variables defined: $var_count"
    else
        warn "⚠️  No root variables.tf found"
    fi

    # 10. Check root outputs
    log "Checking root outputs..."
    if [[ -f "main.tf" ]]; then
        local output_count=$(grep -c '^output' main.tf)
        log "✅ Root outputs defined: $output_count"
    else
        warn "⚠️  No main.tf found"
    fi

    # 11. Check environment tfvars
    log "Checking environment tfvars..."
    if [[ -f "environments/$ENVIRONMENT.tfvars" ]]; then
        log "✅ Environment tfvars: environments/$ENVIRONMENT.tfvars"
    else
        warn "⚠️  Environment tfvars not found: environments/$ENVIRONMENT.tfvars"
    fi

    # 12. Run plan if requested
    if [[ "$RUN_PLAN" == "true" ]]; then
        if [[ ! -f backend.hcl ]]; then
            error "Terraform plan requires terraform/backend.hcl; run make bootstrap-state first"
            ((VALIDATION_ERRORS++))
            exit "$VALIDATION_ERRORS"
        fi
        log "Running terraform plan for $ENVIRONMENT..."
        if terraform plan -var-file="environments/$ENVIRONMENT.tfvars" -detailed-exitcode -out=tfplan.binary; then
            log "✅ Plan successful (no changes)"
        else
            local exit_code=$?
            if [[ $exit_code -eq 2 ]]; then
                log "✅ Plan successful (changes pending)"
            else
                error "❌ Plan failed"
                ((VALIDATION_ERRORS++))
            fi
        fi
    fi

    # Summary
    echo
    log "=========================================="
    if [[ $VALIDATION_ERRORS -eq 0 ]]; then
        log "All validations PASSED ✅"
    else
        error "Validations FAILED: $VALIDATION_ERRORS error(s)"
    fi
    log "=========================================="

    exit $VALIDATION_ERRORS
}

main "$@"