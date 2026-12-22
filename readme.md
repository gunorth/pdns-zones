# Gestion des zones Private DNS Azure

Ce depot prepare et peut deployer les zones Azure Private DNS pour les services
PaaS. Le script principal utilise actuellement la definition MySQL reduite
`Deploy-Private-DNS-Zones.alz_policy_set_definition_mysql.json`, qui conserve
uniquement `privatelink.mysql.database.azure.com`.

Le modele Bicep cree les zones DNS privees dans un groupe de ressources, puis
les lie aux VNet hub configures. Les liaisons ont
`registrationEnabled: false`.

Ce projet ne cree pas de private endpoints, d'enregistrements DNS applicatifs
ni d'affectations Azure Policy.

> **Attention : [pdns-zones.start.ps1](./pdns-zones.start.ps1) execute le bloc
> What-If par defaut. Avec `-Apply`, il execute le What-If puis lance
> immediatement le deploiement reel, sans demander de confirmation.**

## Fichiers

| Fichier | Role |
| --- | --- |
| [pdns-zones.start.ps1](./pdns-zones.start.ps1) | Charge la definition locale, construit les noms de zones, execute What-If et peut lancer le deploiement. |
| [pdns-zones.config.json](./pdns-zones.config.json) | Parametres du groupe de ressources, des VNet, des regions et des zones a traiter. |
| [pdns-zones.bicep](./pdns-zones.bicep) | Cree les zones DNS et leurs liaisons aux VNet, avec un parallelisme limite a 25 par boucle. |
| [Deploy-Private-DNS-Zones.alz_policy_set_definition_mysql.json](./Deploy-Private-DNS-Zones.alz_policy_set_definition_mysql.json) | Definition reduite contenant uniquement la zone DNS privee MySQL. |
| [Deploy-Private-DNS-Zones.alz_policy_set_definition.json](./Deploy-Private-DNS-Zones.alz_policy_set_definition.json) | Definition complete conservant les autres zones de reference. |
| [whatif-result.json](./whatif-result.json) | Dernier resultat What-If au format JSON. |
| [whatif-result.txt](./whatif-result.txt) | Rapport What-If lisible genere avec le dernier resultat. |

## Prerequis

- Windows et PowerShell 7, dans une nouvelle session.
- Bicep CLI accessible dans le `PATH`.
- Un compte Azure autorise a deployer et gerer les zones DNS dans le groupe cible,
  et a lier les VNet concernes.
- Pour le parcours Bicep : un groupe de ressources et des VNet deja existants.

### Installation initiale

Installer les versions de modules utilisees pour ce projet si elles sont absentes :

```powershell
Install-Module Az.Accounts -RequiredVersion 5.5.5 -Scope CurrentUser -Repository PSGallery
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
Import-Module Az.Accounts -RequiredVersion 5.5.5 -ErrorAction Stop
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

Modifier [pdns-zones.config.json](./pdns-zones.config.json) selon votre
environnement :

```json
{
  "resourceGroupName": "<groupe de ressources des zones DNS>",
  "hubVnetIds": [
    "/subscriptions/<subscription-id>/resourceGroups/<rg-hub>/providers/Microsoft.Network/virtualNetworks/<vnet-hub>"
  ],
  "regions": ["francecentral", "westeurope"],
  "definitionFile": "Deploy-Private-DNS-Zones.alz_policy_set_definition_mysql.json",
  "excludeRegex": "\\.data\\.privatelink\\.azurecr\\.io$"
}
```

- `resourceGroupName` : groupe cible dans l'abonnement selectionne.
- `hubVnetIds` : IDs complets des VNet existants. Chaque zone sera liee a
  **tous** ces VNet.
- `regions` : noms techniques presents dans la table
  `dnzZoneRegionShortNames` du fichier de definition.
- `definitionFile` : chemin du fichier de definition, relatif au dossier du
  script. Pour utiliser toutes les zones, choisir
  `Deploy-Private-DNS-Zones.alz_policy_set_definition.json`.
- `excludeRegex` : expression reguliere des zones a exclure ; utiliser `""`
  pour ne rien exclure. Doubler les barres obliques inverses dans le JSON.

Les tableaux `hubVnetIds` et `regions` doivent contenir au moins une valeur.
Le script charge et valide cette configuration avant toute commande Azure.

Le parametre Bicep `zoneNames` doit recevoir le tableau de chaines `$zones`,
et non l'objet `$zoneNames` lu directement depuis le JSON.

## 1. Previsualiser les changements

Dans [pdns-zones.config.json](./pdns-zones.config.json), verifier que les
valeurs correspondent a votre environnement.
Sans `-Apply`, seule la simulation est executee :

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

Apres relecture du rapport, verifier une nouvelle fois le contexte Azure et
relancer le script avec `-Apply` :

```powershell
Get-AzContext
.\pdns-zones.start.ps1 -Apply
```

Cette execution relance le What-If, puis cree ou met a jour les zones et les
liaisons du modele sans confirmation supplementaire. Si le What-If echoue avec
une erreur, le deploiement n'est pas lance.
Les noms des liaisons sont construits sous la forme `link-<nom-du-vnet>`.

## Depannage

- **Az.Resources ne peut pas etre charge** : fermer la session, en ouvrir une
  nouvelle et importer Az.Accounts 5.5.5 avant Az.Resources 10.2.1.
- **Cannot find Bicep** : verifier `bicep --version` et ajouter le dossier
  contenant `bicep.exe` au `PATH` de la session.
- **Le proxy ou la source PSGallery est inaccessible** : verifier le VPN, le
  proxy d'entreprise et `Get-PSRepository`. Les modules doivent etre obtenus
  depuis une source autorisee par l'organisation.
- **Object, expected String** : transmettre `-zoneNames $zones`, pas
  `-zoneNames $zoneNames`.
- **Region absente** : verifier le nom technique dans
  `dnzZoneRegionShortNames` du JSON.
- **Fichier introuvable** : lancer le script depuis le dossier du projet.
- **Acces refuse** : verifier l'abonnement actif, les droits sur le groupe
  cible et les droits de liaison sur les VNet.
