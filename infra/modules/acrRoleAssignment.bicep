// Grants AcrPull on an existing ACR (in its own resource group, typically a
// different one than the AKS cluster's — the endpoint-security-dashboard
// repo's ACR) to a principal. Deployed as a module scoped to the ACR's
// resource group from infra/aks.bicep (`scope: resourceGroup(acrResourceGroupName)`),
// since AKS's cluster RG and the shared ACR's RG are typically different.
// Equivalent to `az aks create --attach-acr` / `az role assignment create
// --scope <acr-id> --role AcrPull`, but declarative and re-runnable.
@description('Name of the existing ACR to grant pull access to.')
param acrName string

@description('Object (principal) ID to grant AcrPull — the AKS kubelet managed identity.')
param principalId string

var acrPullRoleId = '7f951dda-4ed3-4680-a904-e5885646b28d'

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

resource acrPullAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(acr.id, principalId, acrPullRoleId)
  scope: acr
  properties: {
    principalId: principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', acrPullRoleId)
  }
}
