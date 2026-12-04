#!/usr/bin/env python3
"""
rotate-secrets.py - Rotate database password in SSM Parameter Store
with zero-downtime deployment coordination.

Usage:
    python3 rotate-secrets.py [--region REGION] [--dry-run] [--redeploy] [--notify]
"""

import argparse
import boto3
import secrets
import string
import sys
import json
import subprocess
from datetime import datetime
from typing import Optional, List, Dict, Any


class SecretRotator:
    def __init__(self, region: str = "us-east-1"):
        self.region = region
        self.ssm = boto3.client("ssm", region_name=region)
        self.ec2 = boto3.client("ec2", region_name=region)
        self.param_name = "/todo-app/db/password"
        self.history_param = "/todo-app/db/password-history"

    def generate_password(self, length: int = 32) -> str:
        """Generate cryptographically secure password."""
        alphabet = string.ascii_letters + string.digits + "!@#$%^&*"
        return ''.join(secrets.choice(alphabet) for _ in range(length))

    def get_current_password(self) -> str:
        """Get current password from SSM."""
        resp = self.ssm.get_parameter(Name=self.param_name, WithDecryption=True)
        return resp["Parameter"]["Value"]

    def get_password_history(self) -> List[str]:
        """Get password history from SSM."""
        try:
            resp = self.ssm.get_parameter(Name=self.history_param, WithDecryption=False)
            return json.loads(resp["Parameter"]["Value"])
        except self.ssm.exceptions.ParameterNotFound:
            return []

    def save_password_history(self, history: List[str]) -> None:
        """Save password history to SSM (keep last 5)."""
        self.ssm.put_parameter(
            Name=self.history_param,
            Value=json.dumps(history[-5:]),
            Type="String",
            Overwrite=True,
            Description="Password rotation history"
        )

    def rotate(self, dry_run: bool = False) -> str:
        """Rotate the database password."""
        new_password = self.generate_password()

        if dry_run:
            print(f"[DRY RUN] Would rotate password.")
            print(f"  New password (first 8 chars): {new_password[:8]}...")
            return new_password

        # Store new password
        self.ssm.put_parameter(
            Name=self.param_name,
            Value=new_password,
            Type="SecureString",
            Overwrite=True,
            Description=f"Rotated on {datetime.utcnow().isoformat()}Z"
        )

        # Update history
        history = self.get_password_history()
        history.append(f"{datetime.utcnow().isoformat()}Z:{new_password[:8]}...")
        self.save_password_history(history)

        print(f"✅ Password rotated successfully.")
        print(f"  New version stored in SSM Parameter Store")
        return new_password

    def find_instances(self) -> List[str]:
        """Find running EC2 instances with TodoApp tag."""
        resp = self.ec2.describe_instances(
            Filters=[
                {"Name": "tag:Name", "Values": ["TodoApp*"]},
                {"Name": "instance-state-name", "Values": ["running"]}
            ]
        )

        instance_ids = [
            i["InstanceId"]
            for r in resp["Reservations"]
            for i in r["Instances"]
        ]
        return instance_ids

    def trigger_redeploy(self, instance_ids: List[str]) -> Dict[str, Any]:
        """Trigger application redeploy via SSM Run Command."""
        if not instance_ids:
            raise RuntimeError("No running instances found")

        print(f"🔄 Triggering redeploy on {len(instance_ids)} instance(s)...")

        commands = [
            "/opt/todo-app/fetch-secrets.sh",
            "cd /opt/todo-app && docker compose -f docker-compose.prod.yml pull",
            "cd /opt/todo-app && docker compose -f docker-compose.prod.yml up -d --remove-orphans --force-recreate",
            "sleep 15",
            "curl -f http://localhost/ || exit 1",
            "curl -f http://localhost/api/tasks || exit 1",
            "echo 'Redeploy successful!'"
        ]

        resp = self.ssm.send_command(
            InstanceIds=instance_ids,
            DocumentName="AWS-RunShellScript",
            Parameters={"commands": commands},
            TimeoutSeconds=600,
            Comment=f"Redeploy after secret rotation - {datetime.utcnow().isoformat()}Z"
        )

        command_id = resp["Command"]["CommandId"]
        print(f"  SSM Command ID: {command_id}")

        # Wait for completion
        return self.wait_for_command(command_id, instance_ids)

    def wait_for_command(self, command_id: str, instance_ids: List[str], timeout: int = 600) -> Dict[str, Any]:
        """Wait for SSM command to complete."""
        import time
        start_time = time.time()

        while time.time() - start_time < timeout:
            resp = self.ssm.list_command_invocations(
                CommandId=command_id,
                Details=True
            )

            all_complete = True
            all_success = True

            for invocation in resp.get("CommandInvocations", []):
                status = invocation.get("Status", "")
                if status in ["InProgress", "Pending", "Delayed"]:
                    all_complete = False
                    break
                elif status not in ["Success"]:
                    all_success = False

            if all_complete:
                if all_success:
                    print(f"✅ Redeploy completed successfully")
                    return {"success": True, "command_id": command_id}
                else:
                    # Get error output
                    for invocation in resp.get("CommandInvocations", []):
                        for plugin in invocation.get("CommandPlugins", []):
                            if plugin.get("Status") != "Success":
                                output = plugin.get("Output", "")
                                print(f"❌ Redeploy failed on {invocation['InstanceId']}:")
                                print(output[-2000:])  # Last 2000 chars
                    return {"success": False, "command_id": command_id}

            time.sleep(10)

        raise TimeoutError(f"Command {command_id} timed out after {timeout}s")


def send_notification(message: str, color: str = "#36a64f") -> None:
    """Send notification to Slack/Discord webhook."""
    import os
    import urllib.request

    webhook_url = os.environ.get("SLACK_WEBHOOK_URL") or os.environ.get("DISCORD_WEBHOOK_URL")
    if not webhook_url:
        return

    if "discord" in webhook_url:
        payload = {"content": message}
    else:
        payload = {"attachments": [{"color": color, "text": message}]}

    try:
        req = urllib.request.Request(
            webhook_url,
            data=json.dumps(payload).encode(),
            headers={"Content-Type": "application/json"}
        )
        urllib.request.urlopen(req, timeout=10)
    except Exception as e:
        print(f"Warning: Failed to send notification: {e}")


def main():
    parser = argparse.ArgumentParser(description="Rotate DB password in SSM Parameter Store")
    parser.add_argument("--region", default="us-east-1", help="AWS region")
    parser.add_argument("--dry-run", action="store_true", help="Simulate rotation without changes")
    parser.add_argument("--redeploy", action="store_true", help="Trigger application redeploy after rotation")
    parser.add_argument("--notify", action="store_true", help="Send notification on completion")
    parser.add_argument("--force", action="store_true", help="Skip confirmation prompt")
    args = parser.parse_args()

    rotator = SecretRotator(args.region)

    # Confirmation
    if not args.dry_run and not args.force:
        confirm = input("This will rotate the database password and require app redeploy. Continue? (y/N) ")
        if confirm.lower() != 'y':
            print("Cancelled.")
            sys.exit(0)

    # Rotate
    new_password = rotator.rotate(dry_run=args.dry_run)

    # Redeploy if requested
    if args.redeploy and not args.dry_run:
        instances = rotator.find_instances()
        result = rotator.trigger_redeploy(instances)

        if not result["success"]:
            print("❌ Redeploy failed!")
            if args.notify:
                send_notification(
                    f"🚨 *Secret Rotation Failed*\nRedeploy failed after password rotation.\nManual intervention required!",
                    "#ff0000"
                )
            sys.exit(1)

    # Notify
    if args.notify:
        send_notification(
            f"🔐 *Secret Rotated Successfully*\nNew password stored in SSM.\nRedeploy: {'Yes' if args.redeploy else 'No (manual required)'}",
            "#36a64f"
        )

    print("\n✅ Secret rotation complete!")
    if not args.redeploy and not args.dry_run:
        print("⚠️  Remember to redeploy the application to pick up the new password:")
        print("   ./scripts/deploy/deploy.sh production latest")


if __name__ == "__main__":
    main()