// EP-5 story 4 — 1-node AKS sandbox for the Kubernetes stretch goal.
// Deliberately minimal: system node pool only, cheapest sane VM size,
// Azure CNI overlay (no dedicated pod-subnet planning needed for a 1-node
// demo), ACR attach via a cross-resource-group role assignment module.
//
// Cost control (per the plan's risk register): this cluster is meant to be
// deployed, demoed, evidence captured, and torn down THE SAME DAY — see
// ../scripts/deploy-demo.ps1 and ../scripts/teardown.ps1. It is not meant
// to run continuously.
targetScope = 'resourceGroup'

@description('Azure region for the cluster.')
param location string = resourceGroup().location

@description('AKS cluster resource name.')
@minLength(3)
@maxLength(24)
param clusterName string = 'aks-sandbox'

@description('DNS prefix for the cluster API server.')
param dnsPrefix string = '${clusterName}-dns'

@description('Kubernetes version. Leave empty to use AKS\'s current default.')
param kubernetesVersion string = ''

@description('System node pool VM size — cheapest sane size for a 1-node demo cluster (2 vCPU / 4GB RAM).')
param nodeVmSize string = 'Standard_B2s'

@description('System node pool OS disk size (GB).')
param osDiskSizeGB int = 30

@description('Name of the existing ACR to attach (e.g. the endpoint-security-dashboard repo\'s ACR).')
param acrName string

@description('Resource group the ACR lives in (may differ from this deployment\'s resource group).')
param acrResourceGroupName string

@description('Tags applied to all resources in this deployment.')
param tags object = {
  project: 'EP-5-aks-sandbox'
  managedBy: 'bicep'
  costControl: 'deploy-demo-teardown-same-day'
}

resource aks 'Microsoft.ContainerService/managedClusters@2023-10-01' = {
  name: clusterName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    kubernetesVersion: empty(kubernetesVersion) ? null : kubernetesVersion
    dnsPrefix: dnsPrefix
    agentPoolProfiles: [
      {
        name: 'system'
        mode: 'System'
        type: 'VirtualMachineScaleSets'
        count: 1
        vmSize: nodeVmSize
        osType: 'Linux'
        osDiskSizeGB: osDiskSizeGB
        osDiskType: 'Managed'
        enableAutoScaling: false
        maxPods: 30
      }
    ]
    networkProfile: {
      // Azure CNI overlay: pod IPs come from an overlay address space
      // rather than consuming VNet IPs 1:1 — the right default for a
      // small/throwaway cluster where you don't want to pre-plan a large
      // pod subnet. networkPolicy is deliberately omitted rather than
      // set to 'none' - its accepted values are API-version sensitive,
      // and no NetworkPolicy enforcement is needed for a single-pod demo.
      networkPlugin: 'azure'
      networkPluginMode: 'overlay'
      loadBalancerSku: 'standard'
    }
    enableRBAC: true
    // AAD/local-account config intentionally left at platform defaults —
    // this is a same-day-teardown sandbox, not a hardened long-lived
    // cluster. Do not reuse this Bicep as-is for anything persistent.
  }
}

// ACR attach: grants the AKS kubelet identity (the identity nodes use to
// pull images — distinct from the cluster's control-plane identity above)
// AcrPull on the existing registry, scoped to that registry's own resource
// group. Equivalent to `az aks create --attach-acr`.
module acrAttach 'modules/acrRoleAssignment.bicep' = {
  name: 'acrAttach'
  scope: resourceGroup(acrResourceGroupName)
  params: {
    acrName: acrName
    principalId: aks.properties.identityProfile.kubeletidentity.objectId
  }
}

output clusterName string = aks.name
output nodeResourceGroup string = aks.properties.nodeResourceGroup
output kubeletIdentityObjectId string = aks.properties.identityProfile.kubeletidentity.objectId
