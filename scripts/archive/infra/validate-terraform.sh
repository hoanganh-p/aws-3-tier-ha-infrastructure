#!/bin/bash
# validate-terraform.sh - Comprehensive Terraform validation
# Usage: ./validate-terraform.sh [--fix] [--plan] [--verbose]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

FIX=false
RUN_PLAN=false
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --fix) FIX=true ;;
        --plan) RUN_PLAN=true ;;
        --verbose|-v) VERBOSE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [options]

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

# Use log_info, log_warn, log_error, log_debug from aws-helpers.sh
# Define local aliases for consistency
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { log_debug "$@"; }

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
    log "Terraform Validation"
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
    if terraform init -upgrade >/dev/null 2>&1; then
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

    # 5. Check for deprecated syntax (terraform 1.5+)
    log "Checking for deprecated syntax..."
    if grep -r "count.*=" --include="*.tf" . | grep -v "for_each" | grep -v ".terraform" >/dev/null; then
        warn "⚠️  Found 'count' usage - consider 'for_each' for resources"
    else
        log "✅ No deprecated count usage"
    fi

    # 6. Check for hardcoded values
    log "Checking for hardcoded values..."
    local hardcoded=$(grep -r "us-east-1\|262232992721\|j1e7s5i4" --include="*.tf" . | grep -v ".terraform" | grep -v "variable\|output\|default" | wc -l)
    if [[ $hardcoded -gt 0 ]]; then
        warn "⚠️  Found $hardcoded potential hardcoded values (review for variables)"
    else
        log "✅ No obvious hardcoded values"
    fi

    # 7. Check for sensitive data in code
    log "Checking for sensitive data..."
    if grep -ri "password\|secret\|key" --include="*.tf" . | grep -v ".terraform" | grep -v "variable\|output\|ssm\|random" | grep -i "value\|default" >/dev/null; then
        warn "⚠️  Potential sensitive data in code (review)"
    else
        log "✅ No sensitive data in plain text"
    fi

    # 8. Validate variable definitions
    log "Checking variable definitions..."
    if [[ -f "variables.tf" ]]; then
        local var_count=$(grep -c '^variable' variables.tf)
        log "✅ Variables defined: $var_count"
    else
        warn "⚠️  No variables.tf found"
    fi

    # 9. Check outputs
    log "Checking outputs..."
    if [[ -f "outputs.tf" ]]; then
        local output_count=$(grep -c '^output' outputs.tf)
        log "✅ Outputs defined: $output_count"
    else
        warn "⚠️  No outputs.tf found"
    fi

    # 10. Run plan if requested
    if [[ "$RUN_PLAN" == "true" ]]; then
        log "Running terraform plan..."
        if terraform plan -detailed-exitcode -out=tfplan.binary; then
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