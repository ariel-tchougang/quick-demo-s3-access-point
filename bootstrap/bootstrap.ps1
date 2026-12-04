<#
.SYNOPSIS
  Bootstrap of the S3 Access Points quick demo (run it before class).

.DESCRIPTION
  1. Account 2 (optional): role of the external client TransAlp      (CloudFormation)
  2. Account 1: data lake bucket + roles Marketing, Finance, DataAdmin (CloudFormation)
  3. Uploads the datasets of data\ (one folder per client)
  4. Renders the policies of policies\ into generated\ with your real account IDs, bucket
     name and Region: ready to paste in the console during the demo
  5. Writes generated\demo-links.md: Switch role links and direct console links
  Without -PartnerProfile, only the internal part (account 1) is prepared.

.EXAMPLE
  .\bootstrap\bootstrap.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1
#>
param(
    [string]$DataLakeProfile = '',
    [string]$PartnerProfile = '',
    [string]$Region = ''
)
$ErrorActionPreference = 'Continue'   # native commands: exit codes are checked explicitly
$root = Split-Path -Parent $PSScriptRoot

function Assert-Success([string]$What) {
    if ($LASTEXITCODE -ne 0) { Write-Host "$What failed (exit code $LASTEXITCODE)" -ForegroundColor Red; exit 1 }
}

$dlProfileArgs = @(); if ($DataLakeProfile) { $dlProfileArgs = @('--profile', $DataLakeProfile) }
if (-not $Region) { $Region = (& aws configure get region @dlProfileArgs) }
if (-not $Region) { Write-Host 'No Region found: use -Region' -ForegroundColor Red; exit 1 }
$dl = $dlProfileArgs + @('--region', $Region)
$pa = @('--profile', $PartnerProfile, '--region', $Region)

$dlAccount = & aws @dl sts get-caller-identity --query Account --output text
Assert-Success 'Reading the data lake account'
$bucket = "quick-demo-datalake-$dlAccount-$Region"
$partnerAccount = ''
if ($PartnerProfile) {
    $partnerAccount = & aws @pa sts get-caller-identity --query Account --output text
    Assert-Success 'Reading the partner account'
    if ($partnerAccount -eq $dlAccount) {
        Write-Host "The partner profile points to the data lake account ($dlAccount): it must be another account." -ForegroundColor Red
        exit 1
    }
}

"Data lake account : $dlAccount"
"Partner account   : $(if ($partnerAccount) { $partnerAccount } else { '(none: internal part only)' })"
"Region            : $Region"
"Bucket            : $bucket"

if ($partnerAccount) {
    "`n== 1/5 Partner account: role QuickDemo-TransAlp"
    & aws @pa cloudformation deploy --template-file "$root\bootstrap\partner-account.yaml" `
        --stack-name quick-demo-s3ap-partner --capabilities CAPABILITY_NAMED_IAM `
        --parameter-overrides "DataLakeBucketName=$bucket" --no-fail-on-empty-changeset
    Assert-Success 'Partner stack'
} else {
    "`n== 1/5 Partner account: skipped"
}

"`n== 2/5 Data lake account: bucket and roles"
& aws @dl cloudformation deploy --template-file "$root\bootstrap\datalake-account.yaml" `
    --stack-name quick-demo-s3ap-datalake --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset
Assert-Success 'Data lake stack'

"`n== 3/5 Datasets"
& aws @dl s3 sync "$root\data" "s3://$bucket/" --only-show-errors
if ($LASTEXITCODE -ne 0) {
    Write-Host 'Upload refused: is the demo bucket policy already applied? Run cleanup.ps1, or delete the bucket policy, then run again.' -ForegroundColor Red
    exit 1
}
& aws @dl s3 ls "s3://$bucket/" --recursive | ForEach-Object { '   ' + ($_ -split '\s+', 4)[3] }

"`n== 4/5 Policies ready to paste -> generated\"
$generated = Join-Path $root 'generated'
New-Item -ItemType Directory -Force -Path $generated | Out-Null
foreach ($src in Get-ChildItem (Join-Path $root 'policies') -Filter '*.json') {
    $text = Get-Content -Raw $src.FullName
    if (-not $partnerAccount -and $text.Contains('{{PARTNER_ACCOUNT}}')) { continue }
    $text = $text.Replace('{{BUCKET}}', $bucket).Replace('{{DATALAKE_ACCOUNT}}', $dlAccount)
    $text = $text.Replace('{{PARTNER_ACCOUNT}}', $partnerAccount).Replace('{{REGION}}', $Region)
    [IO.File]::WriteAllText((Join-Path $generated $src.Name), $text)   # UTF-8 without BOM
    "   generated\$($src.Name)"
}

"`n== 5/5 Demo links -> generated\demo-links.md"
$console = "https://$Region.console.aws.amazon.com/s3"
function Get-SwitchRoleUrl($Role, $Account, $Name, $Color) {
    "https://signin.aws.amazon.com/switchrole?roleName=$Role&account=$Account&displayName=$Name&color=$Color"
}
function Get-AccessPointUrl($Account, $Ap, $Prefix) {
    $url = "$console/ap/$Account/$Ap`?region=$Region"
    if ($Prefix) { $url += "&prefix=$Prefix" }
    $url
}
$lines = @(
    '# Demo links', '',
    "Data lake account ``$dlAccount``, partner account ``$(if ($partnerAccount) { $partnerAccount } else { 'none' })``, Region ``$Region``, bucket ``$bucket``.", '',
    '## Switch role (signed in to the data lake account)',
    "- DataAdmin: $(Get-SwitchRoleUrl QuickDemo-DataAdmin $dlAccount DataAdmin B7CA9D)",
    "- Marketing: $(Get-SwitchRoleUrl QuickDemo-Marketing $dlAccount Marketing 99BCE3)",
    "- Finance: $(Get-SwitchRoleUrl QuickDemo-Finance $dlAccount Finance FAD791)"
)
if ($partnerAccount) {
    $lines += @('', '## Switch role (signed in to the partner account)',
        "- TransAlp: $(Get-SwitchRoleUrl QuickDemo-TransAlp $partnerAccount TransAlp F2B0A9)")
}
$lines += @('', '## Bucket (direct access)',
    "- Bucket: $console/buckets/$bucket`?region=$Region",
    "- Bucket, finance/payroll/: $console/buckets/$bucket`?region=$Region&prefix=finance/payroll/",
    '', '## Access points (account 1)',
    "- marketing-ap, root (expected: denied): $(Get-AccessPointUrl $dlAccount marketing-ap '')",
    "- marketing-ap, marketing/: $(Get-AccessPointUrl $dlAccount marketing-ap 'marketing/')",
    "- marketing-ap, finance/ (expected: denied): $(Get-AccessPointUrl $dlAccount marketing-ap 'finance/')",
    "- finance-ap, finance/: $(Get-AccessPointUrl $dlAccount finance-ap 'finance/')")
if ($partnerAccount) {
    $lines += @('', '## Cross-account access point (account 2)',
        "- transalp-ap, transalp/: $(Get-AccessPointUrl $partnerAccount transalp-ap 'transalp/')",
        "- transalp-ap, finance/ (expected: denied; visible = too broad bucket policy): $(Get-AccessPointUrl $partnerAccount transalp-ap 'finance/')")
}
[IO.File]::WriteAllText((Join-Path $generated 'demo-links.md'), (($lines -join "`n") + "`n"))
$lines

"`nReady. During the demo, paste the files of generated\ in this order: 1, 2, 3, then 4 (account 2) and 5."
