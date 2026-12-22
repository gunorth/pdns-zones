<#
PREREQUIS - A executer dans une nouvelle session PowerShell 7.

Installation initiale (si les outils ne sont pas deja installes) :
  Install-Module Az.Accounts -RequiredVersion 5.5.3 -Scope CurrentUser -Repository PSGallery
  Install-Module Az.Resources -RequiredVersion 10.2.1 -Scope CurrentUser -Repository PSGallery
  az bicep install
  Si Azure CLI (az) est absent : https://aka.ms/bicep-install

Preparation de chaque nouvelle session (respecter l'ordre des imports) :
  Import-Module Az.Accounts -RequiredVersion 5.5.3 -ErrorAction Stop
  Import-Module Az.Resources -RequiredVersion 10.2.1 -ErrorAction Stop
  $env:PATH = "$HOME\.azure\bin;$env:PATH"
  bicep --version
  Connect-AzAccount
  Set-AzContext -Subscription '<ID de votre abonnement>'

Verifier avant execution :
  - Le groupe de ressources cible et les VNet a lier existent.
  - Le compte dispose des droits de deploiement et de gestion des zones DNS
    dans le groupe cible, et du droit de liaison sur les VNet.
  - Le fichier pdns-zones.config.json est renseigne.
  - Le JSON de definitions et pdns-zones.bicep sont presents.
  - Lancer le script depuis son dossier (le chemin Bicep final est relatif).

Sans -Apply, le script execute uniquement le What-If.
Avec -Apply, il effectue le What-If puis lance le deploiement reel.
#>

param(
  [switch]$Apply
)

$configPath = Join-Path $PSScriptRoot 'pdns-zones.config.json'
$config = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop

foreach ($key in @('resourceGroupName', 'definitionFile')) {
  if ($config.$key -isnot [string] -or [string]::IsNullOrWhiteSpace($config.$key)) {
    throw "Le parametre '$key' doit etre une chaine non vide dans $configPath."
  }
}
foreach ($key in @('hubVnetIds', 'regions')) {
  if ($config.$key -isnot [array] -or $config.$key.Count -eq 0) {
    throw "Le parametre '$key' doit etre un tableau non vide dans $configPath."
  }
  foreach ($value in $config.$key) {
    if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value)) {
      throw "Les valeurs de '$key' doivent etre des chaines non vides dans $configPath."
    }
  }
}
if ($config.excludeRegex -isnot [string]) {
  throw "Le parametre 'excludeRegex' doit etre une chaine dans $configPath."
}
try {
  $excludePattern = [regex]::new($config.excludeRegex)
} catch [System.ArgumentException] {
  throw "Le parametre 'excludeRegex' est invalide dans $configPath : $($_.Exception.Message)"
}

$RgDns = $config.resourceGroupName
$HubVnetIds = $config.hubVnetIds
$Regions = $config.regions
$definitionPath = Join-Path $PSScriptRoot $config.definitionFile
$def = Get-Content -LiteralPath $definitionPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop

$zoneNames  = $def.properties.parameters.dnsZoneNames.defaultValue
$shortNames = $def.properties.parameters.dnzZoneRegionShortNames.defaultValue

#Write-Host $zoneNames

foreach ($r in $Regions) {
  $code = $shortNames.$r
  if (-not $code) { throw "Région '$r' absente de dnzZoneRegionShortNames (nom technique attendu, ex. francecentral)" }
  Write-Host "Région $r -> code $code"
}

$zones = foreach ($p in $zoneNames.PSObject.Properties) {
  if ([string]::IsNullOrWhiteSpace($p.Value)) { continue }
  foreach ($r in $Regions) {
    $p.Value.Replace('{regionName}', $r).Replace('{regionCode}', $shortNames.$r)
  }
}
$zones = @($zones | Sort-Object -Unique | Where-Object {
  $config.excludeRegex -eq '' -or -not $excludePattern.IsMatch($_)
})
Write-Host "$($zones.Count) zones à traiter"

# 1) Dry-run
$whatIfPath = Join-Path $PSScriptRoot 'whatif-result.json'
$whatIfResult = Get-AzResourceGroupDeploymentWhatIfResult -ResourceGroupName $RgDns -TemplateFile ".\pdns-zones.bicep" -zoneNames $zones -hubVnetIds $HubVnetIds -ResultFormat FullResourcePayloads -ErrorAction Stop
$whatIfResult | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $whatIfPath -Encoding utf8 -ErrorAction Stop
Write-Host "Résultat What-If enregistré : $whatIfPath"

$whatIfReportPath = Join-Path $PSScriptRoot 'whatif-result.txt'
$whatIfReport = & {
  "WHAT-IF - Groupe de ressources : $RgDns"
  "Statut : $($whatIfResult.Status)"
  ""
  "RESUME PAR ACTION"
  ($whatIfResult.Changes | Group-Object ChangeType | Sort-Object Name |
    Select-Object @{ Name = 'Action'; Expression = { $_.Name } }, Count |
    Format-Table -AutoSize | Out-String -Width 300).TrimEnd()
  ""
  "Create = creation ; Modify = modification ; Delete = suppression"
  "NoChange = inchange ; Ignore = ignore ; Deploy = redeploiement ; Unsupported = non analyse"
  ""
  "CHANGEMENTS PREVUS (NoChange et Ignore masques)"
  $changes = @($whatIfResult.Changes | Where-Object { $_.ChangeType -notin @('NoChange', 'Ignore') })
  if ($changes.Count -eq 0) {
    "Aucun changement prevu."
  } else {
    ($changes | Sort-Object ChangeType, RelativeResourceId |
      Select-Object ChangeType, RelativeResourceId |
      Format-Table -AutoSize -Wrap | Out-String -Width 300).TrimEnd()
    foreach ($change in $changes) {
      if ($change.UnsupportedReason) {
        "Non analyse : $($change.RelativeResourceId) - $($change.UnsupportedReason)"
      }
      if ($change.Delta) {
        ""
        "DETAIL DES PROPRIETES : $($change.RelativeResourceId)"
        $change.Delta | ConvertTo-Json -Depth 100
      }
    }
  }
}
$whatIfReport | Set-Content -LiteralPath $whatIfReportPath -Encoding utf8 -ErrorAction Stop
$whatIfReport | Out-Host
Write-Host "Rapport lisible enregistré : $whatIfReportPath"


# 2) Création des private DNS
if ($Apply) {
  New-AzResourceGroupDeployment -ResourceGroupName $RgDns `
    -Name "pdns-zones-$(Get-Date -Format yyyyMMddHHmm)" `
    -TemplateFile .\pdns-zones.bicep `
    -zoneNames $zones -hubVnetIds $HubVnetIds -ErrorAction Stop
}