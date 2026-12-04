<#
.SYNOPSIS
  Rehearsal check: tests the whole allow/deny matrix with the real roles, through the CLI.
  Run it once the demo is complete (bucket policy 5 applied, the 3 access points created).

.EXAMPLE
  .\bootstrap\verify.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1
#>
param(
    [string]$DataLakeProfile = '',
    [string]$PartnerProfile = '',
    [string]$Region = ''
)
$ErrorActionPreference = 'Continue'

$dlProfileArgs = @(); if ($DataLakeProfile) { $dlProfileArgs = @('--profile', $DataLakeProfile) }
if (-not $Region) { $Region = (& aws configure get region @dlProfileArgs) }
if (-not $Region) { Write-Host 'No Region found: use -Region' -ForegroundColor Red; exit 1 }
$dl = $dlProfileArgs + @('--region', $Region)
$pa = @('--profile', $PartnerProfile, '--region', $Region)

$dlAccount = & aws @dl sts get-caller-identity --query Account --output text
if ($LASTEXITCODE -ne 0) { exit 1 }
$bucket = "quick-demo-datalake-$dlAccount-$Region"
$ap1 = "arn:aws:s3:${Region}:${dlAccount}:accesspoint"
$mktKey = 'marketing/campaigns/2026-q4-campaigns.csv'
$finKey = 'finance/payroll/2026-10-payroll-by-department.csv'
$taKey = 'transalp/deliveries/2026-11-deliveries.csv'
$script:passed = 0; $script:failed = 0

# Gets temporary credentials of a role
function Set-RoleCredential([string]$RoleName, [string[]]$AwsArgs, [string]$Account) {
    $out = & aws @AwsArgs sts assume-role --role-arn "arn:aws:iam::${Account}:role/$RoleName" `
        --role-session-name quick-demo-verify --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text
    if ($LASTEXITCODE -ne 0) { Write-Host "Cannot assume $RoleName" -ForegroundColor Red; exit 1 }
    $script:creds = ($out -split '\s+')
    "`n--- as $RoleName"
}

# Runs an AWS CLI command with the role credentials; returns 'ALLOW', 'DENY' or 'ERROR (...)'
function Invoke-AsRole([string[]]$CliArgs) {
    $saved = @{}
    foreach ($name in 'AWS_PROFILE', 'AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_SESSION_TOKEN') {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
    }
    $errFile = [IO.Path]::GetTempFileName()
    try {
        [Environment]::SetEnvironmentVariable('AWS_PROFILE', $null)
        $env:AWS_ACCESS_KEY_ID = $script:creds[0]
        $env:AWS_SECRET_ACCESS_KEY = $script:creds[1]
        $env:AWS_SESSION_TOKEN = $script:creds[2]
        & aws --region $Region @CliArgs 2> $errFile | Out-Null
        $code = $LASTEXITCODE
        $err = Get-Content -Raw $errFile
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Remove-Item $errFile -ErrorAction SilentlyContinue
    }
    if ($code -eq 0) { return 'ALLOW' }
    if ($err -match 'AccessDenied|Forbidden|\(403\)') { return 'DENY' }
    $detail = [regex]::Match([string]$err, 'NoSuch[A-Za-z]+|InvalidAccessPoint[A-Za-z]*').Value
    return "ERROR ($detail)"
}
function Read-S3Object([string]$Target, [string]$Key) { Invoke-AsRole @('s3api', 'head-object', '--bucket', $Target, '--key', $Key) }
function Get-S3Listing([string]$Target, [string]$Prefix) {
    $cliArgs = @('s3api', 'list-objects-v2', '--bucket', $Target, '--delimiter', '/', '--max-items', '1')
    if ($Prefix) { $cliArgs += @('--prefix', $Prefix) }
    Invoke-AsRole $cliArgs
}
function Test-Access([string]$Expected, [string]$Label, [string]$Got) {
    if ($Got -eq $Expected) {
        $script:passed++; Write-Host ('  PASS  {0,-62} {1}' -f $Label, $Got) -ForegroundColor Green
    } else {
        $script:failed++; Write-Host ('  FAIL  {0,-62} expected {1}, got {2}' -f $Label, $Expected, $Got) -ForegroundColor Red
    }
}

Set-RoleCredential QuickDemo-Marketing $dl $dlAccount
Test-Access DENY  'direct bucket, read finance/ (the Wild West is over)'   (Read-S3Object $bucket $finKey)
Test-Access DENY  'direct bucket, read marketing/ (access points only)'     (Read-S3Object $bucket $mktKey)
Test-Access ALLOW 'marketing-ap, read marketing/'                           (Read-S3Object "$ap1/marketing-ap" $mktKey)
Test-Access ALLOW 'marketing-ap, list marketing/'                           (Get-S3Listing "$ap1/marketing-ap" 'marketing/')
Test-Access DENY  'marketing-ap, list the root (other folders stay hidden)' (Get-S3Listing "$ap1/marketing-ap" '')
Test-Access DENY  'marketing-ap, read finance/ (outside its folder)'        (Read-S3Object "$ap1/marketing-ap" $finKey)
Test-Access DENY  'finance-ap, read finance/ (not its door)'                (Read-S3Object "$ap1/finance-ap" $finKey)

Set-RoleCredential QuickDemo-Finance $dl $dlAccount
Test-Access ALLOW 'finance-ap, read finance/'                               (Read-S3Object "$ap1/finance-ap" $finKey)
Test-Access DENY  'finance-ap, read marketing/ (outside its folder)'        (Read-S3Object "$ap1/finance-ap" $mktKey)
Test-Access DENY  'direct bucket, read finance/'                            (Read-S3Object $bucket $finKey)

Set-RoleCredential QuickDemo-DataAdmin $dl $dlAccount
Test-Access ALLOW 'direct bucket, read finance/ (the only exception)'       (Read-S3Object $bucket $finKey)
Test-Access ALLOW 'direct bucket, list the root'                            (Get-S3Listing $bucket '')
Test-Access DENY  'marketing-ap, read marketing/ (not its door)'            (Read-S3Object "$ap1/marketing-ap" $mktKey)

if ($PartnerProfile) {
    $partnerAccount = & aws @pa sts get-caller-identity --query Account --output text
    if ($LASTEXITCODE -ne 0) { exit 1 }
    $ap2 = "arn:aws:s3:${Region}:${partnerAccount}:accesspoint/transalp-ap"
    Set-RoleCredential QuickDemo-TransAlp $pa $partnerAccount
    Test-Access ALLOW 'transalp-ap, read transalp/'                         (Read-S3Object $ap2 $taKey)
    Test-Access ALLOW 'transalp-ap, list transalp/'                         (Get-S3Listing $ap2 'transalp/')
    Test-Access DENY  'transalp-ap, list the root'                          (Get-S3Listing $ap2 '')
    Test-Access DENY  'transalp-ap, read finance/ (ALLOW = variant policy)' (Read-S3Object $ap2 $finKey)
    Test-Access DENY  'direct bucket, read transalp/'                       (Read-S3Object $bucket $taKey)
}

"`n$($script:passed) passed, $($script:failed) failed"
if ($script:failed -gt 0) { exit 1 }
