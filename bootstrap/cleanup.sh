#!/bin/bash
# Cleanup of the S3 Access Points quick demo, in the only order that works:
# access points (both accounts) -> bucket policy (its guardrail blocks direct access)
# -> empty the bucket -> CloudFormation stacks -> generated/
#
#   ./bootstrap/cleanup.sh --datalake-profile main --partner-profile partner --region eu-west-1 [--yes]

set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DL_PROFILE=""; PARTNER_PROFILE=""; REGION=""; YES=""
while [ $# -gt 0 ]; do
  case "$1" in
    --datalake-profile) DL_PROFILE="$2"; shift 2 ;;
    --partner-profile)  PARTNER_PROFILE="$2"; shift 2 ;;
    --region)           REGION="$2"; shift 2 ;;
    --yes)              YES=1; shift ;;
    *) echo "Usage: $0 [--datalake-profile P] [--partner-profile P] [--region R] [--yes]"; exit 1 ;;
  esac
done
[ -n "$REGION" ] || REGION=$(aws configure get region ${DL_PROFILE:+--profile "$DL_PROFILE"} || true)
[ -n "$REGION" ] || { echo "No Region found: use --region"; exit 1; }

dl() { aws ${DL_PROFILE:+--profile "$DL_PROFILE"} --region "$REGION" "$@"; }
pa() { aws --profile "$PARTNER_PROFILE" --region "$REGION" "$@"; }

DL_ACCOUNT=$(dl sts get-caller-identity --query Account --output text) || exit 1
BUCKET="quick-demo-datalake-${DL_ACCOUNT}-${REGION}"

echo "This deletes the demo access points, the bucket $BUCKET and its content, and the demo stacks."
if [ -z "$YES" ]; then
  read -r -p "Continue? [y/N] " answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || exit 1
fi

if [ -n "$PARTNER_PROFILE" ]; then
  PARTNER_ACCOUNT=$(pa sts get-caller-identity --query Account --output text) || exit 1
  echo "== Partner account: access point transalp-ap"
  pa s3control delete-access-point --account-id "$PARTNER_ACCOUNT" --name transalp-ap 2>/dev/null \
    && echo "   deleted" || echo "   not found"
fi

echo "== Data lake account: access points"
for ap in marketing-ap finance-ap; do
  dl s3control delete-access-point --account-id "$DL_ACCOUNT" --name "$ap" 2>/dev/null \
    && echo "   $ap deleted" || echo "   $ap not found"
done

echo "== Bucket policy, then content"
dl s3api delete-bucket-policy --bucket "$BUCKET" 2>/dev/null || true
dl s3 rm "s3://$BUCKET" --recursive --only-show-errors 2>/dev/null || true

echo "== Stacks"
dl cloudformation delete-stack --stack-name quick-demo-s3ap-datalake
[ -n "$PARTNER_PROFILE" ] && pa cloudformation delete-stack --stack-name quick-demo-s3ap-partner
dl cloudformation wait stack-delete-complete --stack-name quick-demo-s3ap-datalake && echo "   data lake stack deleted"
if [ -n "$PARTNER_PROFILE" ]; then
  pa cloudformation wait stack-delete-complete --stack-name quick-demo-s3ap-partner && echo "   partner stack deleted"
fi

rm -rf "$ROOT/generated"
echo "Done."
