#!/bin/bash
# Rehearsal check: tests the whole allow/deny matrix with the real roles, through the CLI.
# Run it once the demo is complete (bucket policy 5 applied, the 3 access points created).
#
#   ./bootstrap/verify.sh --datalake-profile main --partner-profile partner --region eu-west-1

set -uo pipefail
DL_PROFILE=""; PARTNER_PROFILE=""; REGION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --datalake-profile) DL_PROFILE="$2"; shift 2 ;;
    --partner-profile)  PARTNER_PROFILE="$2"; shift 2 ;;
    --region)           REGION="$2"; shift 2 ;;
    *) echo "Usage: $0 [--datalake-profile P] [--partner-profile P] [--region R]"; exit 1 ;;
  esac
done
[ -n "$REGION" ] || REGION=$(aws configure get region ${DL_PROFILE:+--profile "$DL_PROFILE"} || true)
[ -n "$REGION" ] || { echo "No Region found: use --region"; exit 1; }

dl() { aws ${DL_PROFILE:+--profile "$DL_PROFILE"} --region "$REGION" "$@"; }
pa() { aws --profile "$PARTNER_PROFILE" --region "$REGION" "$@"; }

DL_ACCOUNT=$(dl sts get-caller-identity --query Account --output text) || exit 1
BUCKET="quick-demo-datalake-${DL_ACCOUNT}-${REGION}"
AP1="arn:aws:s3:$REGION:$DL_ACCOUNT:accesspoint"
MKT_KEY=marketing/campaigns/2026-q4-campaigns.csv
FIN_KEY=finance/payroll/2026-10-payroll-by-department.csv
TA_KEY=transalp/deliveries/2026-11-deliveries.csv
ERR=$(mktemp)
PASSED=0; FAILED=0

# Gets temporary credentials of a role: $1 = role name, $2 = dl|pa, $3 = account
assume() {
  local out
  out=$($2 sts assume-role --role-arn "arn:aws:iam::$3:role/$1" --role-session-name quick-demo-verify \
        --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text) || return 1
  read -r AK SK ST <<<"$out"
  echo; echo "--- as $1"
}
as_role() {
  env -u AWS_PROFILE AWS_ACCESS_KEY_ID="$AK" AWS_SECRET_ACCESS_KEY="$SK" AWS_SESSION_TOKEN="$ST" \
    aws --region "$REGION" "$@"
}
read_obj() { as_role s3api head-object --bucket "$1" --key "$2"; }
list()     { as_role s3api list-objects-v2 --bucket "$1" ${2:+--prefix "$2"} --delimiter / --max-items 1; }

# $1 = expected (ALLOW|DENY), $2 = label, then the test command
check() {
  local expected=$1 label=$2 got; shift 2
  if "$@" >/dev/null 2>"$ERR"; then got=ALLOW
  elif grep -qE 'AccessDenied|Forbidden|\(403\)' "$ERR"; then got=DENY
  else got="ERROR ($(grep -oE 'NoSuch[A-Za-z]+|InvalidAccessPoint[A-Za-z]*' "$ERR" | head -1 || true))"
  fi
  if [ "$got" = "$expected" ]; then
    PASSED=$((PASSED + 1)); printf '  PASS  %-62s %s\n' "$label" "$got"
  else
    FAILED=$((FAILED + 1)); printf '  FAIL  %-62s expected %s, got %s\n' "$label" "$expected" "$got"
  fi
}

assume QuickDemo-Marketing dl "$DL_ACCOUNT" || exit 1
check DENY  "direct bucket, read finance/ (the Wild West is over)"   read_obj "$BUCKET" "$FIN_KEY"
check DENY  "direct bucket, read marketing/ (access points only)"     read_obj "$BUCKET" "$MKT_KEY"
check ALLOW "marketing-ap, read marketing/"                           read_obj "$AP1/marketing-ap" "$MKT_KEY"
check ALLOW "marketing-ap, list marketing/"                           list "$AP1/marketing-ap" marketing/
check DENY  "marketing-ap, list the root (other folders stay hidden)" list "$AP1/marketing-ap" ""
check DENY  "marketing-ap, read finance/ (outside its folder)"        read_obj "$AP1/marketing-ap" "$FIN_KEY"
check DENY  "finance-ap, read finance/ (not its door)"                read_obj "$AP1/finance-ap" "$FIN_KEY"

assume QuickDemo-Finance dl "$DL_ACCOUNT" || exit 1
check ALLOW "finance-ap, read finance/"                               read_obj "$AP1/finance-ap" "$FIN_KEY"
check DENY  "finance-ap, read marketing/ (outside its folder)"        read_obj "$AP1/finance-ap" "$MKT_KEY"
check DENY  "direct bucket, read finance/"                            read_obj "$BUCKET" "$FIN_KEY"

assume QuickDemo-DataAdmin dl "$DL_ACCOUNT" || exit 1
check ALLOW "direct bucket, read finance/ (the only exception)"       read_obj "$BUCKET" "$FIN_KEY"
check ALLOW "direct bucket, list the root"                            list "$BUCKET" ""
check DENY  "marketing-ap, read marketing/ (not its door)"            read_obj "$AP1/marketing-ap" "$MKT_KEY"

if [ -n "$PARTNER_PROFILE" ]; then
  PARTNER_ACCOUNT=$(pa sts get-caller-identity --query Account --output text) || exit 1
  AP2="arn:aws:s3:$REGION:$PARTNER_ACCOUNT:accesspoint/transalp-ap"
  assume QuickDemo-TransAlp pa "$PARTNER_ACCOUNT" || exit 1
  check ALLOW "transalp-ap, read transalp/"                           read_obj "$AP2" "$TA_KEY"
  check ALLOW "transalp-ap, list transalp/"                           list "$AP2" transalp/
  check DENY  "transalp-ap, list the root"                            list "$AP2" ""
  check DENY  "transalp-ap, read finance/ (ALLOW = variant policy)"   read_obj "$AP2" "$FIN_KEY"
  check DENY  "direct bucket, read transalp/"                         read_obj "$BUCKET" "$TA_KEY"
fi

rm -f "$ERR"
echo; echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
