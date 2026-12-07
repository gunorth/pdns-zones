targetScope = 'resourceGroup'

@description('Liste des noms de zones à créer')
param zoneNames array

@description('IDs complets des VNet hub à lier (1 par région)')
param hubVnetIds array

param tags object = {}

// Toutes les combinaisons zone × VNet hub
var linkPairs = flatten(map(zoneNames, z => map(hubVnetIds, v => {
  zone: z
  vnetId: v
})))

@batchSize(25)  // limite le parallélisme pour éviter le throttling
resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for z in zoneNames: {
  name: z
  location: 'global'
  tags: tags
}]

@batchSize(25)
resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for p in linkPairs: {
  name: '${p.zone}/link-${last(split(p.vnetId, '/'))}'
  location: 'global'
  tags: tags
  properties: {
    virtualNetwork: { id: p.vnetId }
    registrationEnabled: false
  }
  dependsOn: [ zones ]
}]
