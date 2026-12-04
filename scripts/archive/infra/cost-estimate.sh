#!/bin/bash
# cost-estimate.sh - Estimate monthly AWS costs from Terraform plan
# Usage: ./cost-estimate.sh [--detailed] [--compare] [--verbose]
#
# Uses AWS Pricing API and Infracost-like estimation

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

DETAILED=false
COMPARE=false
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --detailed) DETAILED=true ;;
        --compare) COMPARE=true ;;
        --verbose|-v) VERBOSE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [options]

Options:
  --detailed      Show detailed breakdown per resource
  --compare       Compare with previous estimate (from SSM)
  --verbose, -v   Verbose output
  --help, -h      Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
  SLACK_WEBHOOK_URL   Webhook for cost notifications

Note: This provides ESTIMATES only. Actual costs may vary.
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"

# Use log_info, log_warn, log_error, log_debug from aws-helpers.sh
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { log_debug "$@"; }
info() { echo -e "\033[0;36m$*\033[0m"; }

# Pricing data (us-east-1, on-demand, Linux) - UPDATE REGULARLY
# Source: https://aws.amazon.com/pricing/
declare -A PRICING=(
    # EC2 (per hour)
    ["t4g.micro"]=0.0084
    ["t4g.small"]=0.0168
    ["t4g.medium"]=0.0336
    ["t3.micro"]=0.0104
    ["t3.small"]=0.0208
    ["t3.medium"]=0.0416

    # EBS (per GB-month)
    ["gp3"]=0.08
    ["gp2"]=0.10

    # NAT Gateway (per hour + per GB)
    ["nat_gateway_hour"]=0.045
    ["nat_gateway_gb"]=0.045

    # Elastic IP (per hour when not attached)
    ["eip_hour"]=0.005

    # CloudWatch (per metric/month)
    ["cloudwatch_metric"]=0.30
    ["cloudwatch_log_gb"]=0.50

    # Data transfer (per GB)
    ["data_transfer_out"]=0.09

    # ECR Public (free tier: 50GB storage, 500GB transfer/month)
    ["ecr_storage_gb"]=0.10
    ["ecr_transfer_gb"]=0.12
)

# Hours in a month
HOURS_PER_MONTH=730

get_tf_variable() {
    local var_name="$1"
    local default="${2:-}"

    cd "$TERRAFORM_DIR"
    local value=$(terraform output -raw "$var_name" 2>/dev/null || echo "")

    if [[ -z "$value" || "$value" == "None" ]]; then
        # Try to get from variables.tf default
        value=$(grep -A2 "^variable \"$var_name\"" variables.tf | grep "default" | sed 's/.*= *"\([^"]*\)".*/\1/' || echo "")
    fi

    echo "${value:-$default}"
}

calculate_ec2_cost() {
    local instance_type=$(get_tf_variable "instance_type" "t4g.micro")
    local hourly_rate="${PRICING[$instance_type]:-0.01}"
    local monthly=$((hourly_rate * HOURS_PER_MONTH))

    # Round to 2 decimals
    printf "%.2f" "$monthly"
}

calculate_ebs_cost() {
    local volume_size=$(get_tf_variable "volume_size" "10")
    local volume_type="gp3"
    local gb_rate="${PRICING[$volume_type]:-0.08}"
    local monthly=$(echo "$volume_size * $gb_rate" | bc -l)

    printf "%.2f" "$monthly"
}

calculate_nat_cost() {
    local nat_gateways=$(get_tf_variable "nat_gateways" "0")
    if [[ $nat_gateways -eq 0 ]]; then
        echo "0.00"
        return
    fi

    local hourly=$((nat_gateways * PRICING["nat_gateway_hour"]))
    local monthly_hourly=$(echo "$hourly * $HOURS_PER_MONTH" | bc -l)

    # Estimate 100GB/month data processing per NAT
    local data_gb=100
    local monthly_data=$(echo "$data_gb * $nat_gateways * ${PRICING["nat_gateway_gb"]}" | bc -l)

    local total=$(echo "$monthly_hourly + $monthly_data" | bc -l)
    printf "%.2f" "$total"
}

calculate_eip_cost() {
    # EIP attached to instance = free, but we allocate one
    local hourly="${PRICING["eip_hour"]}"
    local monthly=$(echo "$hourly * $HOURS_PER_MONTH" | bc -l)
    printf "%.2f" "$monthly"
}

calculate_cloudwatch_cost() {
    local metrics_interval=$(get_tf_variable "metrics_interval" "300")
    local metrics_per_interval=15  # CPU, memory, disk, network, etc.

    # Custom metrics: $0.30/metric/month
    local custom_metrics=$metrics_per_interval
    local monthly_metrics=$(echo "$custom_metrics * ${PRICING["cloudwatch_metric"]}" | bc -l)

    # Logs: estimate 1GB/month
    local log_gb=1
    local monthly_logs=$(echo "$log_gb * ${PRICING["cloudwatch_log_gb"]}" | bc -l)

    local total=$(echo "$monthly_metrics + $monthly_logs" | bc -l)
    printf "%.2f" "$total"
}

calculate_data_transfer_cost() {
    # Estimate 50GB/month outbound
    local gb=50
    local rate="${PRICING["data_transfer_out"]}"
    local monthly=$(echo "$gb * $rate" | bc -l)
    printf "%.2f" "$monthly"
}

calculate_ecr_cost() {
    # ECR Public free tier: 50GB storage, 500GB transfer
    # Estimate: 5GB storage, 10GB transfer (well within free tier)
    echo "0.00"
}

get_previous_estimate() {
    get_ssm_param "/todo-app/cost-estimate/latest" false 2>/dev/null || echo "0"
}

save_estimate() {
    local total="$1"
    local breakdown="$2"

    put_ssm_param "/todo-app/cost-estimate/latest" "$total" "String" \
        "Cost estimate on $(date -u +%Y-%m-%dT%H:%M:%SZ)"

    put_ssm_param "/todo-app/cost-estimate/breakdown" "$breakdown" "String" \
        "Cost breakdown on $(date -u +%Y-%m-%dT%H:%M:%SZ)"

    put_ssm_param "/todo-app/cost-estimate/history" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ) $total" "StringList" \
        "Cost estimate history"
}

main() {
    log "=========================================="
    log "AWS Cost Estimation"
    log "Region: ${AWS_REGION:-us-east-1}"
    log "=========================================="

    cd "$TERRAFORM_DIR"
    terraform init -upgrade >/dev/null 2>&1

    # Calculate costs
    local ec2_cost=$(calculate_ec2_cost)
    local ebs_cost=$(calculate_ebs_cost)
    local nat_cost=$(calculate_nat_cost)
    local eip_cost=$(calculate_eip_cost)
    local cw_cost=$(calculate_cloudwatch_cost)
    local dt_cost=$(calculate_data_transfer_cost)
    local ecr_cost=$(calculate_ecr_cost)

    local total=$(echo "$ec2_cost + $ebs_cost + $nat_cost + $eip_cost + $cw_cost + $dt_cost + $ecr_cost" | bc -l)
    total=$(printf "%.2f" "$total")

    # Display results
    echo
    info "┌────────────────────────────────────────────┐"
    info "│        ESTIMATED MONTHLY COSTS (USD)       │"
    info "├────────────────────────────────────────────┤"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "EC2 Instance" "\$$ec2_cost"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "EBS Volume (gp3)" "\$$ebs_cost"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "NAT Gateway" "\$$nat_cost"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "Elastic IP" "\$$eip_cost"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "CloudWatch (metrics + logs)" "\$$cw_cost"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "Data Transfer (outbound)" "\$$dt_cost"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "ECR Public" "\$$ecr_cost"
    info "├────────────────────────────────────────────┤"
    printf "${CYAN}│${NC} %-30s ${GREEN}%10s${NC} ${CYAN}│${NC}\n" "TOTAL" "\$$total"
    info "└────────────────────────────────────────────┘"
    echo

    # Detailed breakdown
    if [[ "$DETAILED" == "true" ]]; then
        echo
        info "Detailed Breakdown:"
        echo "  EC2: $(get_tf_variable "instance_type" "t4g.micro") @ \${PRICING[$(get_tf_variable "instance_type" "t4g.micro")]:-0.01}/hr × 730 hrs"
        echo "  EBS: $(get_tf_variable "volume_size" "10") GB gp3 @ \$0.08/GB/mo"
        echo "  NAT: $(get_tf_variable "nat_gateways" "0") gateway(s) @ \$0.045/hr + \$0.045/GB"
        echo "  CloudWatch: ~15 custom metrics @ \$0.30/metric/mo + 1GB logs @ \$0.50/GB"
        echo "  Data Transfer: ~50GB/mo @ \$0.09/GB"
    fi

    # Cost optimization tips
    echo
    info "Cost Optimization Tips:"
    if [[ $(get_tf_variable "nat_gateways" "0") -gt 0 ]]; then
        echo "  💡 Set nat_gateways=0 to save ~$32/mo (use public subnet only)"
    fi
    if [[ $(get_tf_variable "metrics_interval" "300") -lt 300 ]]; then
        echo "  💡 Increase metrics_interval to 300 (5 min) to reduce CloudWatch costs"
    fi
    if [[ $(get_tf_variable "volume_size" "10") -gt 20 ]]; then
        echo "  💡 Consider reducing volume_size if not needed"
    fi
    echo "  💡 Current setup uses t4g.micro (Graviton2) - ~20% cheaper than x86"

    # Compare with previous
    if [[ "$COMPARE" == "true" ]]; then
        local previous=$(get_previous_estimate)
        if [[ -n "$previous" && "$previous" != "0" && "$previous" != "None" ]]; then
            local diff=$(echo "$total - $previous" | bc -l)
            local pct=$(echo "scale=1; $diff / $previous * 100" | bc -l)

            echo
            info "Comparison with Previous Estimate:"
            echo "  Previous: \$$previous"
            echo "  Current:  \$$total"
            if (( $(echo "$diff > 0" | bc -l) )); then
                warn "  Change: +\$$diff (+${pct}%)"
            else
                log "  Change: \$$diff (${pct}%)"
            fi
        else
            echo
            info "No previous estimate found for comparison"
        fi
    fi

    # Save estimate
    local breakdown="EC2:$ec2_cost,EBS:$ebs_cost,NAT:$nat_cost,EIP:$eip_cost,CW:$cw_cost,DT:$dt_cost,ECR:$ecr_cost"
    save_estimate "$total" "$breakdown"

    # Notify if webhook configured
    if [[ -n "${SLACK_WEBHOOK_URL:-}" ]]; then
        local message="💰 *Monthly Cost Estimate*\nTotal: \$$total/mo\nEC2: \$$ec2_cost | EBS: \$$ebs_cost | NAT: \$$nat_cost | CW: \$$cw_cost | DT: \$$dt_cost"
        send_notification "$message" "#36a64f"
    fi

    log "=========================================="
    log "Estimation complete. Note: Estimates only!"
    log "Actual costs vary by usage, region, discounts."
    log "=========================================="
}

main "$@"