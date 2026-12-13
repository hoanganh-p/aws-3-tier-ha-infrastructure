#!/bin/bash
# Bootstrap EC2 Key Pair for SSH access
# Usage: ./03-key-pair.sh [key_name] [region]
#   key_name: Key pair name (default: todo-app-key)
#   region: AWS region (default: us-east-1)

set -euo pipefail

readonly KEY_NAME="${1:-todo-app-key}"
readonly AWS_REGION="${2:-${AWS_REGION:-us-east-1}}"
readonly OUTPUT_DIR="${3:-$HOME/.ssh}"

echo "=== EC2 Key Pair Bootstrap ==="
echo "Key name: $KEY_NAME"
echo "Region:   $AWS_REGION"
echo "Output:   $OUTPUT_DIR"
echo ""

mkdir -p "$OUTPUT_DIR"
readonly KEY_FILE="$OUTPUT_DIR/$KEY_NAME.pem"

# Check if key exists in AWS
if aws ec2 describe-key-pairs --key-names "$KEY_NAME" --region "$AWS_REGION" >/dev/null 2>&1; then
  echo "⚠ Key pair '$KEY_NAME' already exists in AWS"
  if [[ -f "$KEY_FILE" ]]; then
    echo "✓ Local key file exists: $KEY_FILE"
  else
    echo "⚠ Local key file missing: $KEY_FILE"
    echo "  You need the .pem file to SSH. If lost, delete and recreate:"
    echo "  aws ec2 delete-key-pair --key-name $KEY_NAME --region $AWS_REGION"
  fi
else
  echo "Creating key pair: $KEY_NAME"
  aws ec2 create-key-pair \
    --key-name "$KEY_NAME" \
    --key-type rsa \
    --key-format pem \
    --query 'KeyMaterial' \
    --output text \
    --region "$AWS_REGION" > "$KEY_FILE"
  chmod 400 "$KEY_FILE"
  echo "✓ Created key pair and saved to: $KEY_FILE"
  echo "⚠ IMPORTANT: Backup this file securely! Cannot be recovered."
fi

echo ""
echo "=== Done ==="
echo "Key name:  $KEY_NAME"
echo "Key file:  $KEY_FILE"
echo ""
echo "Next: Set GitHub variable KEY_PAIR_NAME=$KEY_NAME"
echo "      Test SSH: ssh -i $KEY_FILE ec2-user@<instance-ip>"