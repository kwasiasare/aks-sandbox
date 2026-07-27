<#
.SYNOPSIS
    EP-5 AKS stretch-goal demo: deploy a 1-node AKS cluster, attach the
    existing ACR, deploy the dashboard via Helm, and capture evidence.

.DESCRIPTION
    Cost-control rule (see ../README.md and the program plan's risk
    register): deploy, capture evidence, tear down THE SAME DAY. This
    script does not tear down for you  -  run teardown.ps1 immediately after
    you've captured your evidence (screenshots, kubectl output).

    Requires az CLI (already logged in  -  `az login`), kubectl, and helm on
    PATH. Makes real, billable Azure API calls; run only when you actually
    intend to demo the AKS deployment.

.PARAMETER ResourceGroupName
    Resource group to create/use for the AKS sandbox cluster (kept
    separate from the ACR's resource group  -  see -AcrResourceGroupName).

.PARAMETER Location
    Azure region for the new resource group / cluster.

.PARAMETER ClusterName
    AKS cluster resource name.

.PARAMETER AcrName
    Name of the existing ACR to attach  -  the endpoint-security-dashboard
    repo's ACR (infra/main.bicep output `acrName`, e.g. "secdashdevacr").

.PARAMETER AcrResourceGroupName
    Resource group the ACR lives in (typically the security-dashboard
    repo's `rg-secdash-dev`).

.PARAMETER ImageTag
    Image tag to deploy  -  pushed by the security-dashboard repo's
    .github/workflows/image.yml. Defaults to "latest".

.EXAMPLE
    ./scripts/deploy-demo.ps1 `
        -ResourceGroupName rg-aks-sandbox `
        -AcrName secdashdevacr `
        -AcrResourceGroupName rg-secdash-dev
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ResourceGroupName,
    [string]$Location = "uksouth",
    [string]$ClusterName = "aks-sandbox",
    [Parameter(Mandatory)] [string]$AcrName,
    [Parameter(Mandatory)] [string]$AcrResourceGroupName,
    [string]$ImageTag = "latest"
)

$ErrorActionPreference = "Stop"

function Assert-Tool {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "'$Name' is required on PATH but was not found. Install it before running this script."
    }
}

function Assert-Success {
    # Native (non-cmdlet) commands like az/kubectl/helm don't raise a
    # terminating error on failure — $ErrorActionPreference has no effect
    # on them. Call this immediately after every such call.
    param([string]$Description)
    if ($LASTEXITCODE -ne 0) {
        throw "$Description failed with exit code $LASTEXITCODE."
    }
}

Assert-Tool az
Assert-Tool kubectl
Assert-Tool helm

Write-Host "== EP-5 AKS sandbox demo deploy ==" -ForegroundColor Cyan
Write-Host "This creates BILLABLE Azure resources: a 1-node AKS cluster (control plane is free-tier eligible, but the node VM and its disk/networking are not)." -ForegroundColor Yellow
Write-Host "Cost-control rule: tear down the SAME DAY with ./teardown.ps1 after capturing evidence." -ForegroundColor Yellow
Write-Host ""

$account = az account show --output json | ConvertFrom-Json
Assert-Success "az account show"
if (-not $account) {
    throw "'az account show' returned no account. Are you logged in? Run 'az login' first."
}
Write-Host "Subscription: $($account.name) ($($account.id))"
Write-Host "Target resource group: $ResourceGroupName ($Location)"
Write-Host "ACR to attach: $AcrName (resource group: $AcrResourceGroupName)"
Write-Host ""

$confirmation = Read-Host "Type the resource group name '$ResourceGroupName' to confirm and continue"
if ($confirmation -ne $ResourceGroupName) {
    Write-Host "Confirmation text did not match. Aborting  -  nothing was created." -ForegroundColor Red
    exit 1
}

Write-Host "Creating resource group $ResourceGroupName (if it doesn't already exist)..."
az group create --name $ResourceGroupName --location $Location --output none
Assert-Success "az group create"

Write-Host "Verifying ACR '$AcrName' exists in '$AcrResourceGroupName'..."
$acrId = az acr show --name $AcrName --resource-group $AcrResourceGroupName --query id --output tsv
Assert-Success "az acr show (id)"
if (-not $acrId) {
    throw "Could not resolve ACR '$AcrName' in resource group '$AcrResourceGroupName'. Deploy the endpoint-security-dashboard repo's infra/main.bicep first."
}

$bicepParams = @(
    "clusterName=$ClusterName"
    "acrName=$AcrName"
    "acrResourceGroupName=$AcrResourceGroupName"
)

Write-Host "What-if: infra/aks.bicep..."
az deployment group what-if `
    --resource-group $ResourceGroupName `
    --template-file "$PSScriptRoot/../infra/aks.bicep" `
    --parameters $bicepParams
Assert-Success "az deployment group what-if"

Write-Host "Deploying infra/aks.bicep (AKS control-plane provisioning typically takes 5-10 minutes)..."
az deployment group create `
    --resource-group $ResourceGroupName `
    --template-file "$PSScriptRoot/../infra/aks.bicep" `
    --parameters $bicepParams `
    --output none
Assert-Success "az deployment group create"

Write-Host "Fetching cluster credentials..."
az aks get-credentials --resource-group $ResourceGroupName --name $ClusterName --overwrite-existing
Assert-Success "az aks get-credentials"

Write-Host "Verifying node count (expect exactly 1)..."
kubectl get nodes -o wide
Assert-Success "kubectl get nodes"

$acrLoginServer = az acr show --name $AcrName --resource-group $AcrResourceGroupName --query loginServer --output tsv
Assert-Success "az acr show (loginServer)"
$imageRepository = "$acrLoginServer/secdash-web"

Write-Host "Deploying the dashboard via Helm (image: ${imageRepository}:${ImageTag})..."
helm upgrade --install dashboard "$PSScriptRoot/../helm/dashboard" `
    --set image.repository=$imageRepository `
    --set image.tag=$ImageTag `
    --wait --timeout 5m
if ($LASTEXITCODE -ne 0) {
    Write-Host "Helm install failed (exit code $LASTEXITCODE). This commonly happens because AKS RBAC role assignments (e.g. the kubelet identity's AcrPull grant just created above, or the current user's cluster role binding) have not finished propagating yet. Waiting 60s and retrying once..." -ForegroundColor Yellow
    Start-Sleep -Seconds 60
    helm upgrade --install dashboard "$PSScriptRoot/../helm/dashboard" `
        --set image.repository=$imageRepository `
        --set image.tag=$ImageTag `
        --wait --timeout 5m
    Assert-Success "helm upgrade --install (retry after RBAC propagation wait)"
}

Write-Host ""
Write-Host "== Evidence capture ==" -ForegroundColor Cyan
$evidenceDir = Join-Path "$PSScriptRoot/../evidence" (Get-Date -Format 'yyyy-MM-dd')
New-Item -ItemType Directory -Force -Path $evidenceDir | Out-Null

kubectl get all -o wide | Out-File -Encoding utf8 "$evidenceDir/kubectl-get-all.txt"
Assert-Success "kubectl get all"
kubectl get pods -o yaml | Out-File -Encoding utf8 "$evidenceDir/pods.yaml"
Assert-Success "kubectl get pods -o yaml"
helm list --all-namespaces | Out-File -Encoding utf8 "$evidenceDir/helm-list.txt"
Assert-Success "helm list"
az aks show --resource-group $ResourceGroupName --name $ClusterName --output json | Out-File -Encoding utf8 "$evidenceDir/aks-show.json"
Assert-Success "az aks show"

Write-Host "Evidence written to $evidenceDir" -ForegroundColor Green
Write-Host ""
Write-Host "To browse the dashboard, in a separate terminal run:" -ForegroundColor Green
Write-Host "  kubectl port-forward svc/dashboard 8000:80" -ForegroundColor Green
Write-Host "  curl http://127.0.0.1:8000/healthz" -ForegroundColor Green
Write-Host "Then open http://127.0.0.1:8000/ in a browser and save a screenshot to $evidenceDir." -ForegroundColor Green
Write-Host ""
Write-Host "REMINDER: run ./teardown.ps1 -ResourceGroupName $ResourceGroupName TODAY to avoid ongoing AKS cost." -ForegroundColor Red
