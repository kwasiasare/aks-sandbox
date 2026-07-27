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

.EXAMPLE
    ./scripts/teardown.ps1 -ResourceGroupName rg-aks-sandbox
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ResourceGroupName
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw "'az' is required on PATH but was not found."
}

$exists = az group exists --name $ResourceGroupName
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

Write-Host "Deleting resource group $ResourceGroupName..."
az group delete --name $ResourceGroupName --yes --no-wait

Write-Host ""
Write-Host "Deletion started in the background (--no-wait). Verify completion with:" -ForegroundColor Green
Write-Host "  az group exists --name $ResourceGroupName" -ForegroundColor Green
Write-Host "It should print 'false' once the delete finishes (typically 5-15 minutes for an AKS resource group)." -ForegroundColor Green
