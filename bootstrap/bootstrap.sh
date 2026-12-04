#!/bin/bash
# Bootstrap of the S3 Access Points quick demo (run it before class).
#
#   ./bootstrap/bootstrap.sh --datalake-profile main --partner-profile partner --region eu-west-1
#
# 1. Account 2 (optional): role of the external client TransAlp      (CloudFormation)
# 2. Account 1: data lake bucket + roles Marketing, Finance, DataAdmin (CloudFormation)
# 3. Uploads the datasets of data/ (one folder per client)
# 4. Renders the policies of policies/ into generated/ with your real account IDs, bucket
#    name and Region: ready to paste in the console during the demo
# 5. Writes generated/demo-links.md: Switch role links and direct console links
#
# Without --partner-profile, only the internal part (account 1) is prepared.

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

DL_PROFILE=""; PARTNER_PROFILE=""; REGION=""
usage() { echo "Usage: $0 [--datalake-profile P] [--partner-profile P] [--region R]"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --datalake-profile) DL_PROFILE="$2"; shift 2 ;;
    --partner-profile)  PARTNER_PROFILE="$2"; shift 2 ;;
    --region)           REGION="$2"; shift 2 ;;
    -h|--help)          usage; exit 0 ;;
    *)                  usage; exit 1 ;;
  esac
done

[ -n "$REGION" ] || REGION=$(aws configure get region ${DL_PROFILE:+--profile "$DL_PROFILE"} || true)
[ -n "$REGION" ] || { echo "No Region found: use --region"; exit 1; }

dl() { aws ${DL_PROFILE:+--profile "$DL_PROFILE"} --region "$REGION" "$@"; }
pa() { aws --profile "$PARTNER_PROFILE" --region "$REGION" "$@"; }

DL_ACCOUNT=$(dl sts get-caller-identity --query Account --output text)
BUCKET="quick-demo-datalake-${DL_ACCOUNT}-${REGION}"
PARTNER_ACCOUNT=""
if [ -n "$PARTNER_PROFILE" ]; then
  PARTNER_ACCOUNT=$(pa sts get-caller-identity --query Account --output text)
  if [ "$PARTNER_ACCOUNT" = "$DL_ACCOUNT" ]; then
    echo "The partner profile points to the data lake account ($DL_ACCOUNT): it must be another account."
    exit 1
  fi
fi

echo "Data lake account : $DL_ACCOUNT"
echo "Partner account   : ${PARTNER_ACCOUNT:-(none: internal part only)}"
echo "Region            : $REGION"
echo "Bucket            : $BUCKET"

if [ -n "$PARTNER_ACCOUNT" ]; then
  echo; echo "== 1/5 Partner account: role QuickDemo-TransAlp"
  pa cloudformation deploy --template-file "$ROOT/bootstrap/partner-account.yaml" \
    --stack-name quick-demo-s3ap-partner --capabilities CAPABILITY_NAMED_IAM \
    --parameter-overrides "DataLakeBucketName=$BUCKET" --no-fail-on-empty-changeset
else
  echo; echo "== 1/5 Partner account: skipped"
fi

echo; echo "== 2/5 Data lake account: bucket and roles"
dl cloudformation deploy --template-file "$ROOT/bootstrap/datalake-account.yaml" \
  --stack-name quick-demo-s3ap-datalake --capabilities CAPABILITY_NAMED_IAM \
  --no-fail-on-empty-changeset

echo; echo "== 3/5 Datasets"
if ! dl s3 sync "$ROOT/data/" "s3://$BUCKET/" --only-show-errors; then
  echo "Upload refused: is the demo bucket policy already applied? Run cleanup.sh, or delete the bucket policy, then run again."
  exit 1
fi
dl s3 ls "s3://$BUCKET/" --recursive | awk '{print "   " $4}'

echo; echo "== 4/5 Policies ready to paste -> generated/"
mkdir -p "$ROOT/generated"
for src in "$ROOT"/policies/*.json; do
  name=$(basename "$src")
  if [ -z "$PARTNER_ACCOUNT" ] && grep -q '{{PARTNER_ACCOUNT}}' "$src"; then continue; fi
  sed -e "s/{{BUCKET}}/$BUCKET/g" -e "s/{{DATALAKE_ACCOUNT}}/$DL_ACCOUNT/g" \
      -e "s/{{PARTNER_ACCOUNT}}/$PARTNER_ACCOUNT/g" -e "s/{{REGION}}/$REGION/g" \
      "$src" > "$ROOT/generated/$name"
  echo "   generated/$name"
done

echo; echo "== 5/5 Demo links -> generated/demo-links.md"
CONSOLE="https://${REGION}.console.aws.amazon.com/s3"
switch() { echo "https://signin.aws.amazon.com/switchrole?roleName=$1&account=$2&displayName=$3&color=$4"; }
ap() { echo "$CONSOLE/ap/$1/$2?region=$REGION${3:+&prefix=$3}"; }
{
  echo "# Demo links"
  echo
  echo "Data lake account \`$DL_ACCOUNT\`, partner account \`${PARTNER_ACCOUNT:-none}\`, Region \`$REGION\`, bucket \`$BUCKET\`."
  echo
  echo "## Switch role (signed in to the data lake account)"
  echo "- DataAdmin: $(switch QuickDemo-DataAdmin "$DL_ACCOUNT" DataAdmin B7CA9D)"
  echo "- Marketing: $(switch QuickDemo-Marketing "$DL_ACCOUNT" Marketing 99BCE3)"
  echo "- Finance: $(switch QuickDemo-Finance "$DL_ACCOUNT" Finance FAD791)"
  if [ -n "$PARTNER_ACCOUNT" ]; then
    echo
    echo "## Switch role (signed in to the partner account)"
    echo "- TransAlp: $(switch QuickDemo-TransAlp "$PARTNER_ACCOUNT" TransAlp F2B0A9)"
  fi
  echo
  echo "## Bucket (direct access)"
  echo "- Bucket: $CONSOLE/buckets/$BUCKET?region=$REGION"
  echo "- Bucket, finance/payroll/: $CONSOLE/buckets/$BUCKET?region=$REGION&prefix=finance/payroll/"
  echo
  echo "## Access points (account 1)"
  echo "- marketing-ap, root (expected: denied): $(ap "$DL_ACCOUNT" marketing-ap)"
  echo "- marketing-ap, marketing/: $(ap "$DL_ACCOUNT" marketing-ap marketing/)"
  echo "- marketing-ap, finance/ (expected: denied): $(ap "$DL_ACCOUNT" marketing-ap finance/)"
  echo "- finance-ap, finance/: $(ap "$DL_ACCOUNT" finance-ap finance/)"
  if [ -n "$PARTNER_ACCOUNT" ]; then
    echo
    echo "## Cross-account access point (account 2)"
    echo "- transalp-ap, transalp/: $(ap "$PARTNER_ACCOUNT" transalp-ap transalp/)"
    echo "- transalp-ap, finance/ (expected: denied; visible = too broad bucket policy): $(ap "$PARTNER_ACCOUNT" transalp-ap finance/)"
  fi
} > "$ROOT/generated/demo-links.md"
cat "$ROOT/generated/demo-links.md"

echo
echo "Ready. During the demo, paste the files of generated/ in this order: 1, 2, 3, then 4 (account 2) and 5."
