#!/usr/bin/env python3
# rotate-secrets.py - Rotate database password and update SSM
# Usage: python3 rotate-secrets.py [environment] [--dry-run]

import argparse
import boto3
import json
import secrets
import string
import sys
from datetime import datetime
from pathlib import Path
from typing import Optional

def generate_password(length: int = 32) -> str:
    """Generate a secure random password."""
    alphabet = string.ascii_letters + string.digits + "!@#$%^&*"
    return ''.join(secrets.choice(alphabet) for _ in range(length))

def get_terraform_output(tf_dir: str, output_name: str) -> Optional[str]:
    """Get a specific Terraform output value."""
    import subprocess
    try:
        result = subprocess.run(
            ['terraform', 'output', '-raw', output_name],
            cwd=tf_dir,
            capture_output=True,
            text=True,
            check=True
        )
        value = result.stdout.strip()
        return value if value and value != "None" else None
    except subprocess.CalledProcessError:
        return None

def get_ssm_parameter(ssm_client, name: str, decrypt: bool = False) -> Optional[str]:
    """Get SSM parameter value."""
    try:
        response = ssm_client.get_parameter(Name=name, WithDecryption=decrypt)
        return response['Parameter']['Value']
    except ssm_client.exceptions.ParameterNotFound:
        return None
    except Exception as e:
        print(f"Error getting parameter {name}: {e}")
        return None

def put_ssm_parameter(ssm_client, name: str, value: str, param_type: str = 'SecureString',
                      description: str = '', key_id: str = None) -> bool:
    """Put SSM parameter."""
    try:
        params = {
            'Name': name,
            'Value': value,
            'Type': param_type,
            'Overwrite': True,
            'Description': description
        }
        if key_id:
            params['KeyId'] = key_id
        ssm_client.put_parameter(**params)
        return True
    except Exception as e:
        print(f"Error putting parameter {name}: {e}")
        return False

def update_rds_password(rds_client, db_identifier: str, new_password: str) -> bool:
    """Update RDS instance master password."""
    try:
        rds_client.modify_db_instance(
            DBInstanceIdentifier=db_identifier,
            MasterUserPassword=new_password,
            ApplyImmediately=True
        )
        return True
    except Exception as e:
        print(f"Error updating RDS password: {e}")
        return False

def wait_for_rds_available(rds_client, db_identifier: str, timeout: int = 300) -> bool:
    """Wait for RDS instance to be available after modification."""
    import time
    start = time.time()
    while time.time() - start < timeout:
        try:
            response = rds_client.describe_db_instances(DBInstanceIdentifier=db_identifier)
            status = response['DBInstances'][0]['DBInstanceStatus']
            if status == 'available':
                return True
            print(f"  RDS status: {status}, waiting...")
            time.sleep(10)
        except Exception as e:
            print(f"Error checking RDS status: {e}")
            time.sleep(10)
    return False

def deploy_new_password(ssm_client, asg_name: str, region: str, new_password: str) -> bool:
    """Deploy new password to all ASG instances via SSM."""
    ec2 = boto3.client('autoscaling', region_name=region)
    ssm = boto3.client('ssm', region_name=region)

    try:
        # Get ASG instances
        response = ec2.describe_auto_scaling_groups(AutoScalingGroupNames=[asg_name])
        instances = response['AutoScalingGroups'][0]['Instances']
        instance_ids = [i['InstanceId'] for i in instances if i['LifecycleState'] == 'InService']

        if not instance_ids:
            print("No InService instances found")
            return False

        print(f"Deploying to {len(instance_ids)} instances: {instance_ids}")

        # Update password file on each instance
        for instance_id in instance_ids:
            commands = [
                f"printf '%s\\n' '{new_password}' > /tmp/db_password.txt",
                "chmod 600 /tmp/db_password.txt",
                "CURRENT_IMAGE=$(docker inspect --format '{{.Config.Image}}' todo-app-backend)",
                "export ECR_REPOSITORY=${ECR_REPOSITORY:-$(printf '%s' \"$CURRENT_IMAGE\" | cut -d/ -f2)}",
                "export BACKEND_IMAGE_TAG=${CURRENT_IMAGE##*:}",
                "export DB_USER=todo_user DB_NAME=todo_app_aws_ec2_db DB_PASSWORD=\"$(cat /tmp/db_password.txt)\" DB_HOST=\"$(cat /tmp/db_host.txt)\" DB_PORT=\"$(cat /tmp/db_port.txt)\"",
                "cd /opt/todo-app && docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --remove-orphans --force-recreate",
                "sleep 15",
                "curl -f http://localhost:8080/health || exit 1"
            ]

            response = ssm.send_command(
                InstanceIds=[instance_id],
                DocumentName='AWS-RunShellScript',
                Parameters={'commands': commands},
                TimeoutSeconds=600
            )
            command_id = response['Command']['CommandId']

            # Wait for completion
            waiter = ssm.get_waiter('command_executed')
            waiter.wait(CommandId=command_id, InstanceId=instance_id, WaiterConfig={'Delay': 10, 'MaxAttempts': 60})

            # Check result
            invocation = ssm.list_command_invocations(CommandId=command_id, InstanceId=instance_id, Details=True)
            output = invocation['CommandInvocations'][0]['CommandPlugins'][0]['Output']
            if 'Deployment successful' not in output and 'health' not in output.lower():
                print(f"Instance {instance_id} deployment failed: {output}")
                return False

        return True

    except Exception as e:
        print(f"Error deploying to instances: {e}")
        return False

def main():
    parser = argparse.ArgumentParser(description='Rotate database password')
    parser.add_argument('environment', nargs='?', default='production', choices=['production', 'development'])
    parser.add_argument('--dry-run', action='store_true', help='Show what would be done')
    parser.add_argument('--no-deploy', action='store_true', help='Skip deploying to instances')
    args = parser.parse_args()

    tf_dir = str(Path(__file__).resolve().parents[2] / 'terraform')
    region = 'us-east-1'

    print("=" * 50)
    print(f"Secret Rotation - {args.environment}")
    print("=" * 50)

    # Initialize AWS clients
    session = boto3.Session(region_name=region)
    ssm = session.client('ssm')
    rds = session.client('rds')

    # Get RDS identifier from Terraform
    db_identifier = get_terraform_output(tf_dir, 'rds_instance_identifier')
    if not db_identifier:
        db_identifier = f"TodoAppEc2Stack-db"  # Fallback

    asg_name = get_terraform_output(tf_dir, 'asg_name')
    if not asg_name:
        print("ERROR: ASG name not found in Terraform outputs")
        sys.exit(1)

    print(f"RDS Instance: {db_identifier}")
    print(f"ASG Name: {asg_name}")

    # Get current password
    current_password = get_ssm_parameter(ssm, '/todo-app/db/password', decrypt=True)
    if current_password:
        print(f"Current password: {'*' * len(current_password)}")
    else:
        print("No current password found in SSM")

    # Generate new password
    new_password = generate_password(32)
    print(f"New password generated: {'*' * len(new_password)}")

    if args.dry_run:
        print("\n[DRY RUN] Would:")
        print(f"  1. Update RDS instance {db_identifier} password")
        print(f"  2. Update SSM parameter /todo-app/{args.environment}/db/password")
        print(f"  3. Deploy to ASG instances via SSM")
        return

    # 1. Update RDS password
    print("\n1. Updating RDS password...")
    if not update_rds_password(rds, db_identifier, new_password):
        print("ERROR: Failed to update RDS password")
        sys.exit(1)

    print("   Waiting for RDS to be available...")
    if not wait_for_rds_available(rds, db_identifier):
        print("ERROR: RDS did not become available in time")
        sys.exit(1)

    print("   RDS password updated ✅")

    # 2. Update SSM parameter
    print("\n2. Updating SSM parameter...")
    description = f"Rotated on {datetime.utcnow().isoformat()}Z"
    if not put_ssm_parameter(ssm, '/todo-app/db/password', new_password,
                             'SecureString', description):
        print("ERROR: Failed to update SSM parameter")
        sys.exit(1)

    print("   SSM parameter updated ✅")

    # 3. Deploy to instances
    if not args.no_deploy:
        print("\n3. Deploying new password to ASG instances...")
        if not deploy_new_password(ssm, asg_name, region, new_password):
            print("ERROR: Failed to deploy to instances")
            sys.exit(1)
        print("   Deployment to instances completed ✅")
    else:
        print("\n3. Skipping instance deployment (--no-deploy)")

    print("\n" + "=" * 50)
    print("Secret rotation completed successfully! ✅")
    print("=" * 50)

if __name__ == '__main__':
    main()