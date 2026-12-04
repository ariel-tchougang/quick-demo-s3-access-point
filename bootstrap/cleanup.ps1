<#
.SYNOPSIS
  Cleanup of the S3 Access Points quick demo, in the only order that works:
  access points (both accounts) -> bucket policy (its guardrail blocks direct access)
  -> empty the bucket -> CloudFormation stacks -> generated\

.EXAMPLE
  .\bootstrap\cleanup.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1 [-Yes]
#>
param(
    [string]$DataLakeProfile = '',
    [string]$PartnerProfile = '',
    [string]$Region = '',
    [switch]$Yes
)
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot

$dlProfileArgs = @(); if ($DataLakeProfile) { $dlProfileArgs = @('--profile', $DataLakeProfile) }
if (-not $Region) { $Region = (& aws configure get region @dlProfileArgs) }
if (-not $Region) { Write-Host 'No Region found: use -Region' -ForegroundColor Red; exit 1 }
$dl = $dlProfileArgs + @('--region', $Region)
$pa = @('--profile', $PartnerProfile, '--region', $Region)

$dlAccount = & aws @dl sts get-caller-identity --query Account --output text
if ($LASTEXITCODE -ne 0) { exit 1 }
$bucket = "quick-demo-datalake-$dlAccount-$Region"

"This deletes the demo access points, the bucket $bucket and its content, and the demo stacks."
if (-not $Yes) {
    $answer = Read-Host 'Continue? [y/N]'
    if ($answer -notin 'y', 'Y') { exit 1 }
}

if ($PartnerProfile) {
    $partnerAccount = & aws @pa sts get-caller-identity --query Account --output text
    if ($LASTEXITCODE -ne 0) { exit 1 }
    '== Partner account: access point transalp-ap'
    & aws @pa s3control delete-access-point --account-id $partnerAccount --name transalp-ap 2> $null
    if ($LASTEXITCODE -eq 0) { '   deleted' } else { '   not found' }
}

'== Data lake account: access points'
foreach ($ap in 'marketing-ap', 'finance-ap') {
    & aws @dl s3control delete-access-point --account-id $dlAccount --name $ap 2> $null
    if ($LASTEXITCODE -eq 0) { "   $ap deleted" } else { "   $ap not found" }
}

'== Bucket policy, then content'
& aws @dl s3api delete-bucket-policy --bucket $bucket 2> $null
& aws @dl s3 rm "s3://$bucket" --recursive --only-show-errors 2> $null

'== Stacks'
& aws @dl cloudformation delete-stack --stack-name quick-demo-s3ap-datalake
if ($PartnerProfile) { & aws @pa cloudformation delete-stack --stack-name quick-demo-s3ap-partner }
& aws @dl cloudformation wait stack-delete-complete --stack-name quick-demo-s3ap-datalake
if ($LASTEXITCODE -eq 0) { '   data lake stack deleted' }
if ($PartnerProfile) {
    & aws @pa cloudformation wait stack-delete-complete --stack-name quick-demo-s3ap-partner
    if ($LASTEXITCODE -eq 0) { '   partner stack deleted' }
}

Remove-Item -Recurse -Force (Join-Path $root 'generated') -ErrorAction SilentlyContinue
'Done.'
