#!/usr/bin/env bash
# Hand the CDK stack `all-images` over to Terraform. Run with admin credentials:
#
#   AWS_PROFILE=<admin> scripts/retire-cdk-stack.sh ids      # writes terraform/cdn/terraform.tfvars
#   AWS_PROFILE=<admin> scripts/retire-cdk-stack.sh retire   # retain every resource, delete the stack
#
# `retire` sets DeletionPolicy/UpdateReplacePolicy: Retain on every resource (CDK only retained
# the bucket), updates the stack, then deletes it. The bucket, policy, OAI, certificate and
# distribution keep running unchanged; only CloudFormation's record of them goes away.
# Run `terraform plan` between the two steps and check it imports without replacing anything.
set -euo pipefail

STACK=all-images
REGION=us-east-1
ACCOUNT=137944098548
HERE="$(cd "$(dirname "$0")/.." && pwd)"
export AWS_PAGER=""
# With AWS_PROFILE set, drop exported keys (e.g. librechat's), which would take precedence.
[[ -n "${AWS_PROFILE:-}" ]] && unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN

actual=$(aws sts get-caller-identity --query Account --output text)
[[ "$actual" == "$ACCOUNT" ]] || { echo "wrong account: $actual (want $ACCOUNT)" >&2; exit 1; }

physical_id() {
  aws cloudformation describe-stack-resources --region "$REGION" --stack-name "$STACK" \
    --query "StackResources[?ResourceType=='$1'].PhysicalResourceId | [0]" --output text
}

case "${1:-}" in
  ids)
    dist=$(physical_id AWS::CloudFront::Distribution)
    oai=$(physical_id AWS::CloudFront::CloudFrontOriginAccessIdentity)
    cert=$(physical_id AWS::CertificateManager::Certificate)
    for v in "$dist" "$oai" "$cert"; do [[ "$v" != "None" && -n "$v" ]] || { echo "missing resource in $STACK" >&2; exit 1; }; done
    cat > "$HERE/terraform/cdn/terraform.tfvars" <<EOF
distribution_id           = "$dist"
origin_access_identity_id = "$oai"
certificate_arn           = "$cert"
EOF
    echo "wrote terraform/cdn/terraform.tfvars"
    cat "$HERE/terraform/cdn/terraform.tfvars"
    ;;
  retire)
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    aws cloudformation get-template --region "$REGION" --stack-name "$STACK" --template-stage Original \
      --query TemplateBody --output json > "$tmp/current.json"
    python3 - "$tmp/current.json" "$tmp/retain.json" <<'PY'
import json, sys
t = json.load(open(sys.argv[1]))
if isinstance(t, str):  # YAML/str body; CDK always emits JSON
    t = json.loads(t)
for r in t["Resources"].values():
    r["DeletionPolicy"] = "Retain"
    r["UpdateReplacePolicy"] = "Retain"
# Guarantees the update has a change even if CloudFormation ignores policy-only edits.
t.setdefault("Outputs", {})["HandedToTerraform"] = {"Value": "images-cdn/terraform/cdn"}
json.dump(t, open(sys.argv[2], "w"))
PY
    params=$(aws cloudformation describe-stacks --region "$REGION" --stack-name "$STACK" \
      --query 'Stacks[0].Parameters[].ParameterKey' --output text)
    param_args=()
    for p in $params; do param_args+=("ParameterKey=$p,UsePreviousValue=true"); done
    echo "updating $STACK to retain all resources..."
    aws cloudformation update-stack --region "$REGION" --stack-name "$STACK" \
      --template-body "file://$tmp/retain.json" ${param_args[@]+--parameters "${param_args[@]}"}
    aws cloudformation wait stack-update-complete --region "$REGION" --stack-name "$STACK"
    aws cloudformation describe-stack-resources --region "$REGION" --stack-name "$STACK" \
      --query 'StackResources[].[LogicalResourceId,ResourceType]' --output text
    read -r -p "Delete stack $STACK now (resources above are retained)? [y/N] " ok </dev/tty
    [[ "$ok" == "y" ]] || { echo "stopped; stack updated but not deleted"; exit 0; }
    aws cloudformation delete-stack --region "$REGION" --stack-name "$STACK"
    aws cloudformation wait stack-delete-complete --region "$REGION" --stack-name "$STACK"
    echo "deleted $STACK; check https://i.sathyabh.at/ still serves"
    ;;
  *)
    sed -n 2,9p "$0"; exit 2 ;;
esac
