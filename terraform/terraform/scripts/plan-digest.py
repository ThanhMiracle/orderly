"""Bind manual confirmation to the target and Terraform's proposed changes."""
import hashlib
import json
import os
import sys

plan = json.load(sys.stdin)
if not plan.get("applyable") or plan.get("errored") or plan.get("deferred_changes"):
    sys.exit("Terraform did not produce a complete, applicable plan.")

review = {
    key: os.environ[key]
    for key in ("GITHUB_SHA", "TARGET", "TF_WORKSPACE", "TF_STATE_BUCKET", "AWS_REGION", "TF_ROLE_ARN")
}
# The runner supplies db_password as an ephemeral variable. Never hash a password.
review["variables"] = {k: v for k, v in plan["variables"].items() if k != "db_password"}
review["outputs"] = plan.get("output_changes", {})
for section in ("resource_changes", "resource_drift", "action_invocations"):
    review[section] = sorted(json.dumps(row, sort_keys=True) for row in plan.get(section, []))
print(hashlib.sha256(json.dumps(review, sort_keys=True).encode()).hexdigest())
