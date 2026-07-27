<#
.SYNOPSIS
    Tear down the EP-5 AKS sandbox resource group. Requires typed
    confirmation  -  this is a destructive, irreversible delete.

.DESCRIPTION
    Deletes the entire resource group created by deploy-demo.ps1 (the AKS
    cluster, its node VM, disks, and networking). Does NOT touch the ACR
    or its resource group  -  that belongs to the endpoint-security-dashboard
    repo and is shared/long-lived.

    Run this THE SAME DAY as deploy-demo.ps1, immediately after capturing
    your evidence, per the plan's cost-control rule.

.PARAMETER ResourceGroupName
    The resource group to delete (the one passed to deploy-demo.ps1).

.PARAMETER NoWait
    Escape hatch: fire the delete and return immediately instead of
    polling for completion. If you use this, YOU are responsible for
    verifying the delete actually finished and billing has stopped -
    run `az group exists --name <rg>` yourself until it prints 'false'.

.PARAMETER TimeoutMinutes
    How long to poll for deletion to complete before giving up and
    exiting non-zero (default 20). Ignored when -NoWait is used.

.EXAMPLE
    ./scripts/teardown.ps1 -ResourceGroupName rg-aks-sandbox
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ResourceGroupName,
    [switch]$NoWait,
    [int]$TimeoutMinutes = 20
)

$ErrorActionPreference = "Stop"

function Assert-Success {
    # Native (non-cmdlet) commands like az don't raise a terminating
    # error on failure - $ErrorActionPreference has no effect on them.
    # Call this immediately after every such call.
    param([string]$Description)
    if ($LASTEXITCODE -ne 0) {
        throw "$Description failed with exit code $LASTEXITCODE."
    }
}

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw "'az' is required on PATH but was not found."
}

$exists = az group exists --name $ResourceGroupName
Assert-Success "az group exists"
if ($exists -ne "true") {
    Write-Host "Resource group '$ResourceGroupName' does not exist (already torn down?). Nothing to do." -ForegroundColor Yellow
    exit 0
}

Write-Host "== EP-5 AKS sandbox teardown ==" -ForegroundColor Cyan
Write-Host "This PERMANENTLY DELETES resource group '$ResourceGroupName' and everything in it  -  the AKS cluster, its node VM, disks, and networking." -ForegroundColor Red
Write-Host "This does NOT delete the ACR (it lives in a separate, shared resource group)." -ForegroundColor Yellow
Write-Host "Make sure you have already captured your evidence  -  deploy-demo.ps1 writes it to ../evidence/<date>/, and take your dashboard screenshot before running this." -ForegroundColor Yellow
Write-Host ""

$confirmationPhrase = "delete $ResourceGroupName"
$confirmation = Read-Host "Type '$confirmationPhrase' (exactly) to confirm permanent deletion"
if ($confirmation -ne $confirmationPhrase) {
    Write-Host "Confirmation text did not match. Aborting  -  nothing was deleted." -ForegroundColor Red
    exit 1
}

Write-Host "Starting deletion of resource group $ResourceGroupName..."
az group delete --name $ResourceGroupName --yes --no-wait
Assert-Success "az group delete"

if ($NoWait) {
    Write-Host ""
    Write-Warning "Deletion started in the background but NOT verified by this script (-NoWait was used). You must verify completion - and that billing has stopped - yourself: poll 'az group exists --name $ResourceGroupName' until it prints 'false'."
    exit 0
}

Write-Host "Waiting for deletion to complete (timeout: $TimeoutMinutes minutes)..."
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$stillExists = $true
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 15
    $exists = az group exists --name $ResourceGroupName
    Assert-Success "az group exists"
    if ($exists -ne "true") {
        $stillExists = $false
        break
    }
    $minutesLeft = [math]::Round(($deadline - (Get-Date)).TotalMinutes, 1)
    Write-Host "  ...still deleting ($minutesLeft min left before timeout)"
}

if ($stillExists) {
    Write-Host ""
    Write-Host "Resource group '$ResourceGroupName' still exists after $TimeoutMinutes minutes." -ForegroundColor Red
    Write-Host "Deletion may still be in progress in Azure - re-run this script, or check 'az group exists --name $ResourceGroupName' / the portal yourself before assuming billing has stopped." -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "Resource group '$ResourceGroupName' deleted. Billing for its resources has stopped." -ForegroundColor Green
