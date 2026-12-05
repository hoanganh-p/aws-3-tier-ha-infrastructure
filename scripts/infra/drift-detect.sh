#!/bin/bash
# drift-detect.sh - Detect and optionally remediate Terraform infrastructure drift (modular architecture)
# Usage: ./drift-detect.sh [environment] [--auto-remediate] [--notify] [--verbose]
#
# Designed to run as scheduled job (cron, EventBridge, GitHub Actions)

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

ENVIRONMENT="production"
AUTO_REMEDIATE=false
SEND_NOTIFICATION=false
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --auto-remediate) AUTO_REMEDIATE=true ;;
        --notify) SEND_NOTIFICATION=true ;;
        --verbose|-v) VERBOSE=true ;;
        production|development) ENVIRONMENT="$arg" ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [options]

Arguments:
  environment    Environment to check (production, development) [default: production]

Options:
  --auto-remediate  Automatically apply drift remediation (USE WITH CAUTION)
  --notify          Send notification on drift detection
  --verbose, -v     Verbose output
  --help, -h        Show this help message

Environment Variables:
  AWS_REGION          AWS region
  SLACK_WEBHOOK_URL   Webhook for drift notifications
  TF_VAR_*            Terraform variables

Exit Codes:
  0 - No drift detected
  1 - Drift detected (and not auto-remediated)
  2 - Error during drift detection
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

# Drift report file
DRIFT_REPORT="/tmp/terraform-drift-${ENVIRONMENT}-$(date +%Y%m%d-%H%M%S).json"
DRIFT_SUMMARY="/tmp/terraform-drift-summary-${ENVIRONMENT}-$(date +%Y%m%d-%H%M%S).txt"

send_drift_notification() {
    local status="$1"
    local message="$2"
    local color="$3"

    local webhook_url="${SLACK_WEBHOOK_URL:-}"
    if [[ -z "$webhook_url" ]]; then
        debug "No webhook URL configured"
        return 0
    fi

    local payload=$(jq -n \
        --arg text "$message" \
        --arg color "$color" \
        '{attachments: [{color: $color, text: $text}]}')

    curl -s -X POST "$webhook_url" \
        -H 'Content-Type: application/json' \
        -d "$payload" >/dev/null || warn "Failed to send notification"
}

main() {
    log "=========================================="
    log "Infrastructure Drift Detection - $ENVIRONMENT"
    log "Directory: $TERRAFORM_DIR"
    log "Auto-remediate: $AUTO_REMEDIATE"
    log "=========================================="

    cd "$TERRAFORM_DIR"

    # Initialize Terraform
    log "Initializing Terraform..."
    if [[ ! -f backend.hcl ]]; then
        error "terraform/backend.hcl not found; run make bootstrap-state first"
        exit 2
    fi
    if ! terraform init -upgrade -reconfigure -backend-config=backend.hcl >/dev/null 2>&1; then
        error "Terraform init failed"
        exit 2
    fi

    # Run terraform plan with detailed exit code
    # Exit codes: 0=no changes, 1=error, 2=changes present
    log "Running terraform plan for $ENVIRONMENT..."
    local plan_output
    plan_output=$(terraform plan -var-file="environments/$ENVIRONMENT.tfvars" -detailed-exitcode -out=tfplan.binary 2>&1) || true
    local plan_exit_code=${PIPESTATUS[0]}

    # Save plan output
    echo "$plan_output" > "$DRIFT_SUMMARY"

    case $plan_exit_code in
        0)
            log "✅ No drift detected - infrastructure matches configuration"
            if [[ "$SEND_NOTIFICATION" == "true" ]]; then
                send_drift_notification "success" \
                    "✅ *No Infrastructure Drift*\nEnvironment: $ENVIRONMENT\nTimestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
                    "#36a64f"
            fi
            exit 0
            ;;
        1)
            error "Terraform plan failed"
            cat "$DRIFT_SUMMARY"
            if [[ "$SEND_NOTIFICATION" == "true" ]]; then
                send_drift_notification "error" \
                    "🚨 *Drift Detection Failed*\nEnvironment: $ENVIRONMENT\nError running terraform plan\nTimestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
                    "#ff0000"
            fi
            exit 2
            ;;
        2)
            warn "⚠️  Drift detected - infrastructure has changed"
            ;;
        *)
            error "Unexpected exit code: $plan_exit_code"
            exit 2
            ;;
    esac

    # Convert plan to JSON for detailed analysis
    log "Analyzing drift..."
    terraform show -json tfplan.binary > "$DRIFT_REPORT"

    # Extract resource changes
    local changes=$(jq -r '
        .resource_changes[] |
        select(.change.actions[] | contains("create") or contains("update") or contains("replace") or contains("delete")) |
        "\(.address): \(.change.actions[])"
    ' "$DRIFT_REPORT")

    local create_count=$(echo "$changes" | grep -c "create" || true)
    local update_count=$(echo "$changes" | grep -c "update" || true)
    local replace_count=$(echo "$changes" | grep -c "replace" || true)
    local delete_count=$(echo "$changes" | grep -c "delete" || true)

    # Categorize changes by module
    log "Drift Summary:"
    log "  Create:  $create_count"
    log "  Update:  $update_count"
    log "  Replace: $replace_count"
    log "  Delete:  $delete_count"

    # Changes by module
    local modules=("vpc" "alb" "asg" "security" "iam" "rds" "s3_cloudfront" "monitoring")
    for module in "${modules[@]}"; do
        local module_changes=$(echo "$changes" | grep "module.$module" | wc -l)
        if [[ $module_changes -gt 0 ]]; then
            log "  Module $module: $module_changes change(s)"
        fi
    done

    # Detailed changes
    debug "Detailed changes:"
    echo "$changes" | while IFS= read -r line; do
        debug "  $line"
    done

    # Check for critical changes (deletions, replacements)
    local critical_changes=$(echo "$changes" | grep -E "(delete|replace)" | wc -l)
    if [[ $critical_changes -gt 0 ]]; then
        warn "⚠️  $critical_changes critical change(s) detected (delete/replace)"
    fi

    # Send notification
    if [[ "$SEND_NOTIFICATION" == "true" ]]; then
        local drift_details=$(echo "$changes" | head -20 | sed 's/^/  /')
        local message="⚠️ *Infrastructure Drift Detected*\n"
        message+="Environment: $ENVIRONMENT\n"
        message+="Create: $create_count | Update: $update_count | Replace: $replace_count | Delete: $delete_count\n"
        message+="\nChanges:\n\`\`\`\n$drift_details\n\`\`\`\n"
        message+="Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

        local color="#ffaa00"
        if [[ $critical_changes -gt 0 ]]; then
            color="#ff0000"
        fi

        send_drift_notification "drift" "$message" "$color"
    fi

    # Auto-remediate if requested
    if [[ "$AUTO_REMEDIATE" == "true" ]]; then
        warn "Auto-remediation enabled - applying changes..."

        if [[ $critical_changes -gt 0 ]]; then
            error "Critical changes detected (delete/replace) - refusing to auto-remediate"
            error "Manual review required"
            exit 1
        fi

        log "Applying terraform plan..."
        if terraform apply -auto-approve tfplan.binary; then
            log "✅ Drift remediated successfully"

            if [[ "$SEND_NOTIFICATION" == "true" ]]; then
                send_drift_notification "success" \
                    "✅ *Drift Auto-Remediated*\nEnvironment: $ENVIRONMENT\nChanges applied: $create_count create, $update_count update\nTimestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
                    "#36a64f"
            fi
            exit 0
        else
            error "❌ Auto-remediation failed"
            if [[ "$SEND_NOTIFICATION" == "true" ]]; then
                send_drift_notification "error" \
                    "🚨 *Auto-Remediation Failed*\nEnvironment: $ENVIRONMENT\nManual intervention required\nTimestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
                    "#ff0000"
            fi
            exit 1
        fi
    else
        log "Drift detected but auto-remediation not enabled"
        log "Run with --auto-remediate to apply changes (review first!)"
        exit 1
    fi
}

main "$@"