$projectRoot = Split-Path $PSScriptRoot -Parent

function Get-AzResourceGroupDeploymentWhatIfResult {
  [CmdletBinding()]
  param($ResourceGroupName, $TemplateFile, $zoneNames, $hubVnetIds, $ResultFormat)
  throw 'Cette commande doit etre simulee.'
}

function New-AzResourceGroupDeployment {
  [CmdletBinding()]
  param($ResourceGroupName, $Name, $TemplateFile, $zoneNames, $hubVnetIds)
  throw 'Cette commande doit etre simulee.'
}

Describe 'pdns-zones.start.ps1 -Apply' {
  BeforeEach {
    Copy-Item (Join-Path $projectRoot 'pdns-zones.start.ps1') $TestDrive
    Push-Location $TestDrive

    @{
      resourceGroupName = 'rg-test'
      hubVnetIds = @('/subscriptions/test/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/hub-test')
      regions = @('testregion')
      definitionFile = 'definition-test.json'
      excludeRegex = '^excluded\.'
    } | ConvertTo-Json | Set-Content -LiteralPath 'pdns-zones.config.json' -Encoding utf8
    @{
      properties = @{
        parameters = @{
          dnsZoneNames = @{ defaultValue = @{
            selected = 'privatelink.{regionName}.example'
            excluded = 'excluded.example'
          } }
          dnzZoneRegionShortNames = @{ defaultValue = @{ testregion = 'test' } }
        }
      }
    } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath 'definition-test.json' -Encoding utf8

    Mock Get-AzResourceGroupDeploymentWhatIfResult {
      [pscustomobject]@{
        Status = 'Succeeded'
        Changes = @([pscustomobject]@{
          ChangeType = 'Create'
          RelativeResourceId = 'test'
        })
      }
    }
    Mock New-AzResourceGroupDeployment {}
  }

  AfterEach {
    Pop-Location
  }

  It 'simule sans deployer par defaut et avec Apply false' {
    & .\pdns-zones.start.ps1
    & .\pdns-zones.start.ps1 -Apply:$false

    Assert-MockCalled Get-AzResourceGroupDeploymentWhatIfResult -Exactly 2 -Scope It
    Assert-MockCalled New-AzResourceGroupDeployment -Exactly 0 -Scope It
  }

  It 'deploie apres la simulation avec Apply' {
    & .\pdns-zones.start.ps1 -Apply

    Assert-MockCalled Get-AzResourceGroupDeploymentWhatIfResult -Exactly 1 -Scope It
    Assert-MockCalled New-AzResourceGroupDeployment -Exactly 1 -Scope It -ParameterFilter {
      $zoneNames.Count -eq 1 -and $zoneNames[0] -eq 'privatelink.testregion.example' -and
      $hubVnetIds.Count -eq 1 -and $hubVnetIds[0] -eq '/subscriptions/test/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/hub-test' -and
      $ResourceGroupName -eq 'rg-test'
    }
  }

  It 'ne deploie pas lorsque la simulation echoue' {
    Mock Get-AzResourceGroupDeploymentWhatIfResult { throw 'Echec What-If' }

    { & .\pdns-zones.start.ps1 -Apply } | Should Throw 'Echec What-If'
    Assert-MockCalled New-AzResourceGroupDeployment -Exactly 0 -Scope It
  }

  It 'garde toutes les zones lorsque le filtre est vide' {
    $config = Get-Content .\pdns-zones.config.json -Raw | ConvertFrom-Json
    $config.excludeRegex = ''
    $config | ConvertTo-Json | Set-Content .\pdns-zones.config.json -Encoding utf8

    & .\pdns-zones.start.ps1

    Assert-MockCalled Get-AzResourceGroupDeploymentWhatIfResult -Exactly 1 -Scope It -ParameterFilter {
      $zoneNames.Count -eq 2 -and $zoneNames -contains 'excluded.example'
    }
  }

  It 'refuse une configuration incomplete avant tout appel Azure' {
    $config = Get-Content .\pdns-zones.config.json -Raw | ConvertFrom-Json
    $config.regions = @()
    $config | ConvertTo-Json | Set-Content .\pdns-zones.config.json -Encoding utf8

    { & .\pdns-zones.start.ps1 -Apply } | Should Throw "regions"
    Assert-MockCalled Get-AzResourceGroupDeploymentWhatIfResult -Exactly 0 -Scope It
    Assert-MockCalled New-AzResourceGroupDeployment -Exactly 0 -Scope It
  }

  It 'refuse un identifiant VNet vide avant tout appel Azure' {
    $config = Get-Content .\pdns-zones.config.json -Raw | ConvertFrom-Json
    $config.hubVnetIds = @(' ')
    $config | ConvertTo-Json | Set-Content .\pdns-zones.config.json -Encoding utf8

    { & .\pdns-zones.start.ps1 -Apply } | Should Throw "hubVnetIds"
    Assert-MockCalled Get-AzResourceGroupDeploymentWhatIfResult -Exactly 0 -Scope It
    Assert-MockCalled New-AzResourceGroupDeployment -Exactly 0 -Scope It
  }

  It 'refuse une expression reguliere invalide avant tout appel Azure' {
    $config = Get-Content .\pdns-zones.config.json -Raw | ConvertFrom-Json
    $config.excludeRegex = '['
    $config | ConvertTo-Json | Set-Content .\pdns-zones.config.json -Encoding utf8

    { & .\pdns-zones.start.ps1 -Apply } | Should Throw "excludeRegex"
    Assert-MockCalled Get-AzResourceGroupDeploymentWhatIfResult -Exactly 0 -Scope It
    Assert-MockCalled New-AzResourceGroupDeployment -Exactly 0 -Scope It
  }
}
