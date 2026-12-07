<#
.SYNOPSIS
  Crée (vides) les zones Private DNS de l'initiative ALZ Deploy-Private-DNS-Zones
  et leurs liaisons vers les VNets hub. Idempotent.
  Simulation par défaut : ajouter -Execute pour créer réellement.
#>
[CmdletBinding()]
param(
  [string]   $MgRoot       = "<id-mg-racine>",          # MG où est la définition de l'initiative
  [string]   $SubConn      = "<sub-connectivity-id>",
  [string]   $RgDns        = "rg-alz-dns",              # groupe de ressources des zones
  [string]   $RgLocation   = "francecentral",           # région du RG (les zones sont globales)
  [string[]] $Regions      = @("francecentral", "westeurope"),
  [string[]] $HubVnetIds   = @(                         # un ID par hub régional
    "/subscriptions/63f624e8-6176-4597-ae70-9697220798a0/resourceGroups/rg-alz-dns/providers/Microsoft.Network/virtualNetworks/vnet-demo-privatedns"
  ),
  [string]   $ExcludeRegex = '\.data\.privatelink\.azurecr\.io$',   # zones ACR data exclues
  [string]   $DefFile,                                  # optionnel : fichier JSON local de la définition
  [switch]   $Execute
)

$ErrorActionPreference = 'Stop'
$Tags = @{ managedBy = 'platform-dns'; source = 'alz-initiative' }
$Mode = if ($Execute) { 'CREATION' } else { 'SIMULATION' }
Write-Host "Mode : $Mode" -ForegroundColor Cyan

# 0. Contexte : abonnement Connectivity
Set-AzContext -Subscription $SubConn | Out-Null

# 1. Lire la définition de l'initiative (déployée chez le client, ou fichier local)
if ($DefFile) {
  $def = Get-Content -Path $DefFile -Raw | ConvertFrom-Json
} else {
  $path = "/providers/Microsoft.Management/managementGroups/$MgRoot/providers/Microsoft.Authorization/policySetDefinitions/Deploy-Private-DNS-Zones?api-version=2023-04-01"
  $resp = Invoke-AzRestMethod -Path $path -Method GET
  if ($resp.StatusCode -ne 200) { throw "Lecture de la définition impossible ($($resp.StatusCode)) : $($resp.Content)" }
  $def = $resp.Content | ConvertFrom-Json
}
$zoneNames  = $def.properties.parameters.dnsZoneNames.defaultValue
$shortNames = $def.properties.parameters.dnzZoneRegionShortNames.defaultValue

# 2. Contrôler que chaque région existe dans la table des codes courts
foreach ($r in $Regions) {
  $code = $shortNames.$r
  if (-not $code) { throw "Région '$r' absente de dnzZoneRegionShortNames (nom technique attendu, ex. francecentral)" }
  Write-Host "Région $r -> code $code"
}

# 3. Calculer la liste des zones (globales + régionales par région), dédoublonnée
$zones = foreach ($p in $zoneNames.PSObject.Properties) {
  foreach ($r in $Regions) {
    $p.Value.Replace('{regionName}', $r).Replace('{regionCode}', $shortNames.$r)
  }
}
$zones = @($zones | Sort-Object -Unique | Where-Object { $_ -notmatch $ExcludeRegex })
$zones | Set-Content -Path zones.txt -Encoding utf8
Write-Host "$($zones.Count) zones à traiter (voir zones.txt)"

# 4. Groupe de ressources
$rg = try { Get-AzResourceGroup -Name $RgDns -ErrorAction Stop } catch { $null }
if (-not $rg) {
  Write-Host "[RG] création $RgDns" -ForegroundColor Yellow
  if ($Execute) { New-AzResourceGroup -Name $RgDns -Location $RgLocation -Tag $Tags | Out-Null }
}

# 5. Zones + liaisons
$created = 0; $linked = 0
foreach ($zone in $zones) {
  $existing = try { Get-AzPrivateDnsZone -ResourceGroupName $RgDns -Name $zone -ErrorAction Stop } catch { $null }

  if ($existing) {
    Write-Host "[OK]     $zone existe déjà" -ForegroundColor Green
    $links = @(Get-AzPrivateDnsVirtualNetworkLink -ResourceGroupName $RgDns -ZoneName $zone)
  } else {
    Write-Host "[CREER]  $zone" -ForegroundColor Yellow
    if ($Execute) { New-AzPrivateDnsZone -ResourceGroupName $RgDns -Name $zone -Tag $Tags | Out-Null }
    $created++
    $links = @()
  }

  foreach ($vnetId in $HubVnetIds) {
    # comparaison insensible à la casse (-eq en PowerShell)
    if ($links | Where-Object { $_.VirtualNetworkId -eq $vnetId }) { continue }
    $vnetName = ($vnetId -split '/')[-1]
    Write-Host "         + liaison vers $vnetName"
    if ($Execute) {
      # auto-registration désactivée par défaut (pas de -EnableRegistration)
      New-AzPrivateDnsVirtualNetworkLink -ResourceGroupName $RgDns -ZoneName $zone `
        -Name "link-$vnetName" -VirtualNetworkId $vnetId -Tag $Tags | Out-Null
    }
    $linked++
  }
}

Write-Host "Terminé ($Mode) : $created zone(s) à créer, $linked liaison(s) à créer" -ForegroundColor Cyan