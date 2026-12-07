# Gestion des zones Private DNS Azure

Creation des zones DNS privees definies dans l'initiative Azure Landing Zones
`Deploy-Private-DNS-Zones`, puis liaison de chaque zone aux VNet hub configures.

Les zones sont globales. Les noms regionaux sont generes pour les regions choisies,
les doublons et les valeurs vides sont retires. Les zones ACR data
(`*.data.privatelink.azurecr.io`) sont exclues par defaut.

L'enregistrement automatique des machines virtuelles est desactive sur les
liaisons. Ce projet ne cree pas de private endpoints, de records DNS applicatifs
ou d'affectations Azure Policy.

> **Attention : le script principal effectue actuellement un deploiement reel.
> Le bloc What-If est commente. Suivre la procedure de previsualisation avant
> toute execution.**

## Fichiers

| Fichier | Role |
| --- | --- |
| [pdns-zones.start.ps1](./pdns-zones.start.ps1) | Preparation des noms de zones et deploiement Bicep ; contient aussi le bloc What-If et son rapport. |
| [pdns-zones.bicep](./pdns-zones.bicep) | Zones DNS et liaisons zone x VNet, avec un parallelisme limite a 25 par boucle. |
| [Deploy-Private-DNS-Zones.alz_policy_set_definition.json](./Deploy-Private-DNS-Zones.alz_policy_set_definition.json) | Source locale des noms de zones et des codes regionaux. |
| [createLandingPrivateDNS.ps1](./createLandingPrivateDNS.ps1) | Alternative PowerShell sans Bicep, en simulation par defaut ; execution avec `-Execute`. |

## Prerequis

- Windows et PowerShell 7, dans une **nouvelle session**.
- Bicep CLI accessible dans le `PATH`.
- Un compte Azure autorise a deployer et gerer les zones DNS dans le groupe cible,
  et a lier les VNet concernes.
- Pour le parcours Bicep : un groupe de ressources et des VNet deja existants.

### Installation initiale

Installer les versions de modules utilisees pour ce projet si elles sont absentes :

```powershell
Install-Module Az.Accounts -RequiredVersion 5.5.3 -Scope CurrentUser -Repository PSGallery
Install-Module Az.Resources -RequiredVersion 10.2.1 -Scope CurrentUser -Repository PSGallery
```

Si Azure CLI est installe :

```powershell
az bicep install
```

Sinon, installer Bicep selon la
[documentation Microsoft](https://aka.ms/bicep-install).

### Preparation de chaque session

Importer les modules dans cet ordre pour eviter le chargement d'une ancienne
version d'Az.Accounts :

```powershell
Import-Module Az.Accounts -RequiredVersion 5.5.3 -ErrorAction Stop
Import-Module Az.Resources -RequiredVersion 10.2.1 -ErrorAction Stop

# Chemin de Bicep lorsqu'il est installe par Azure CLI.
$env:PATH = "$HOME\.azure\bin;$env:PATH"
bicep --version

Connect-AzAccount
Set-AzContext -Subscription '<ID de votre abonnement>'
Get-AzContext

Set-Location 'C:\CodeSourceRepository\LandingZone-PrivateDNSManagement'
```

Adapter le chemin du projet si necessaire. Les chemins utilises par le script
principal sont relatifs au dossier de travail.

## Configuration

Modifier les variables en tete de
[pdns-zones.start.ps1](./pdns-zones.start.ps1) :

```powershell
$RgDns = '<groupe de ressources des zones DNS>'
$HubVnetIds = @(
  '/subscriptions/<subscription-id>/resourceGroups/<rg-hub>/providers/Microsoft.Network/virtualNetworks/<vnet-hub>'
)
$Regions = @('francecentral', 'westeurope')
```

- `$RgDns` : groupe cible dans l'abonnement selectionne.
- `$HubVnetIds` : IDs complets des VNet existants. Chaque zone sera liee a
  **tous** ces VNet.
- `$Regions` : noms techniques presents dans la table
  `dnzZoneRegionShortNames` du JSON.
- `$ExcludeRegex` : filtre des zones a exclure.

Le parametre Bicep `zoneNames` doit recevoir le tableau de chaines `$zones`,
et non l'objet `$zoneNames` lu directement depuis le JSON.

## 1. Previsualiser les changements

Dans [pdns-zones.start.ps1](./pdns-zones.start.ps1) :

1. Commenter **toute la commande finale** `New-AzResourceGroupDeployment`,
   y compris ses lignes de continuation.
2. Decommenter le bloc `1) Dry-run`, de `$whatIfPath` jusqu'au message
   `Rapport lisible enregistre`, en conservant les commentaires descriptifs.
3. Executer :

```powershell
.\pdns-zones.start.ps1
```

Ce bloc utilise `Get-AzResourceGroupDeploymentWhatIfResult` : il interroge Azure,
mais ne deploie pas les ressources.

Deux fichiers sont generes a cote du script et remplaces a chaque execution
reussie :

- `whatif-result.txt` : resume par action, liste des changements et details des
  proprietes modifiees. Le rapport est aussi affiche dans le terminal.
- `whatif-result.json` : resultat structure complet.

| Action | Signification |
| --- | --- |
| `Create` | Ressource a creer. |
| `Modify` | Ressource a modifier ; examiner les valeurs avant/apres dans `Delta`. |
| `Delete` | Ressource a supprimer ; verifier avant de poursuivre. |
| `NoChange` | Aucun changement detecte. |
| `Ignore` | Ressource ignoree par ce deploiement, pas une suppression. |
| `Deploy` | Redeploiement prevu, sans detail fiable des differences. |
| `Unsupported` | Analyse non prise en charge ; examiner la raison indiquee. |

Les actions `NoChange` et `Ignore` sont comptees dans le resume, mais masquees
dans la liste detaillee. Le What-If est une estimation, pas une garantie de
reussite du deploiement.

## 2. Deployer

Apres relecture du rapport :

1. Commenter a nouveau le bloc Dry-run.
2. Decommenter toute la commande finale `New-AzResourceGroupDeployment`.
3. Verifier le contexte Azure et relancer le script :

```powershell
Get-AzContext
.\pdns-zones.start.ps1
```

Cette execution cree ou met a jour les zones et les liaisons du modele.
Les noms des liaisons sont construits sous la forme `link-<nom-du-vnet>`.

## Alternative PowerShell sans Bicep

[createLandingPrivateDNS.ps1](./createLandingPrivateDNS.ps1) utilise aussi
le module `Az.PrivateDns`, a installer et importer en plus des modules precedents :

```powershell
Install-Module Az.PrivateDns -Scope CurrentUser -Repository PSGallery
Import-Module Az.PrivateDns -ErrorAction Stop

$parameters = @{
  SubConn    = '<ID de votre abonnement>'
  RgDns      = '<groupe de ressources des zones DNS>'
  HubVnetIds = @('/subscriptions/<subscription-id>/resourceGroups/<rg-hub>/providers/Microsoft.Network/virtualNetworks/<vnet-hub>')
  DefFile    = '.\Deploy-Private-DNS-Zones.alz_policy_set_definition.json'
}

# Simulation par defaut : lectures Azure, sans creation.
.\createLandingPrivateDNS.ps1 @parameters

# Creation reelle, uniquement apres validation.
.\createLandingPrivateDNS.ps1 @parameters -Execute
```

Cette alternative peut creer le groupe de ressources s'il est absent. Sans
`-DefFile`, elle lit la definition depuis le management group indique par
`-MgRoot`, ce qui necessite les droits de lecture correspondants.
Elle exporte la liste des zones dans `zones.txt` dans le dossier de travail.

## Depannage

- **Az.Resources ne peut pas etre charge** : fermer la session, en ouvrir une
  nouvelle et importer Az.Accounts 5.5.3 avant Az.Resources 10.2.1.
- **Cannot find Bicep** : verifier `bicep --version` et ajouter le dossier
  contenant `bicep.exe` au `PATH` de la session.
- **Object, expected String** : transmettre `-zoneNames $zones`, pas
  `-zoneNames $zoneNames`.
- **Region absente** : verifier le nom technique dans
  `dnzZoneRegionShortNames` du JSON.
- **Fichier introuvable** : lancer le script depuis le dossier du projet.
- **Acces refuse** : verifier l'abonnement actif, les droits sur le groupe
  cible et les droits de liaison sur les VNet.
