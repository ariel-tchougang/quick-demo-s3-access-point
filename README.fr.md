# Quick Demo : S3 Access Points (clients internes et cross-account)

*English version: [README.md](README.md)*

**Durée :** environ 17 minutes (+ 3 minutes pour la variante optionnelle)
**Format :** 50/50. Avant le cours, CloudFormation et un script préparent les comptes, les rôles et les données. En cours, tout se passe **dans la console** : bucket policy, access points, et vérifications en changeant de rôle.
**Histoire :** un groupe de distribution exploite un **data lake** central. Trois clients l'utilisent : deux équipes internes (Marketing, Finance) et un partenaire logistique externe (TransAlp, dans un autre compte AWS). Aujourd'hui, le Marketing peut lire la masse salariale de la Finance. On corrige **uniquement côté données** : une porte (access point) par client, un bucket qui ne s'ouvre que par ces portes, et un partenaire qui gère sa propre porte sans jamais voir les autres clients.

```
 Compte 1 : data lake                                        Compte 2 : partenaire
 +-----------------------------------------------------+    +--------------------------+
 |  QuickDemo-Marketing --> [marketing-ap] --+         |    |                          |
 |  QuickDemo-Finance   --> [finance-ap]   --+         |    |  QuickDemo-TransAlp      |
 |                                           v         |    |        |                 |
 |  QuickDemo-DataAdmin ----------> bucket quick-demo-datalake-...  <---- [transalp-ap] |
 |   (seul accès direct)           marketing/ finance/ transalp/  |    |  (cross-account) |
 +-----------------------------------------------------+    +--------------------------+
```

| Persona | Compte | Rôle | Dossier | Entre par |
|---|---|---|---|---|
| Marketing (client interne) | 1 | `QuickDemo-Marketing` | `marketing/` | `marketing-ap` |
| Finance (client interne) | 1 | `QuickDemo-Finance` | `finance/` (chiffre d'affaires, **masse salariale**) | `finance-ap` |
| TransAlp (client externe) | 2 | `QuickDemo-TransAlp` | `transalp/` | `transalp-ap`, créé **dans le compte 2** |
| Admin du data lake | 1 | `QuickDemo-DataAdmin` | tout | le bucket, directement (la seule exception) |

## Fichiers

| Fichier | Rôle |
|---|---|
| [bootstrap/datalake-account.yaml](bootstrap/datalake-account.yaml) | Compte 1 : bucket (SSE-S3, Block Public Access, Bucket owner enforced), rôles Marketing, Finance, DataAdmin |
| [bootstrap/partner-account.yaml](bootstrap/partner-account.yaml) | Compte 2 : rôle TransAlp et sa politique IAM |
| [bootstrap/bootstrap.sh](bootstrap/bootstrap.sh) / [.ps1](bootstrap/bootstrap.ps1) | Déploie les deux piles, charge [data/](data/), génère les politiques dans `generated/`, écrit `generated/demo-links.md` |
| [bootstrap/verify.sh](bootstrap/verify.sh) / [.ps1](bootstrap/verify.ps1) | Répétition : teste les 18 cas de la matrice autorisé / refusé avec les vrais rôles (CLI) |
| [bootstrap/cleanup.sh](bootstrap/cleanup.sh) / [.ps1](bootstrap/cleanup.ps1) | Supprime tout, dans le bon ordre |
| [policies/](policies/) | Modèles de politiques. **Collez les copies générées dans `generated/`**, qui contiennent vos numéros de compte |
| [data/](data/) | Jeux de données fictifs, un dossier par client |

Les politiques à coller, dans l'ordre de la démo :

| Fichier dans `generated/` | Où | Étape |
|---|---|---|
| `1-bucket-policy.json` | Compte 1, bucket > Permissions > Bucket policy | 2 |
| `2-marketing-ap-policy.json` | Compte 1, création de `marketing-ap` | 3 |
| `3-finance-ap-policy.json` | Compte 1, création de `finance-ap` | 3 |
| `4-transalp-ap-policy.json` | **Compte 2**, création de `transalp-ap` | 4 |
| `5-bucket-policy-with-transalp.json` | Compte 1, bucket policy (remplace la 1) | 4 |
| `variant-bucket-policy-with-transalp-too-broad.json` | Compte 1, bucket policy | variante optionnelle |

## Avant le cours (10 min)

**Prérequis**
- Deux comptes AWS, avec un profil AWS CLI pour chacun (ici `main` et `partner`). Avec un seul compte, lancer le bootstrap sans `--partner-profile` et sauter l'étape 4.
- Dans chaque compte, une identité console capable de **changer de rôle**. L'utilisateur root ne le peut pas. Un utilisateur IAM ou une session IAM Identity Center convient.
- Recommandé : activer le **multi-session support** de la console (menu du compte > *Turn on multi-session support*). On obtient un onglet par persona (DataAdmin, Marketing, Finance, TransAlp), chacun d'une couleur différente.

**Bootstrap**
```bash
./bootstrap/bootstrap.sh --datalake-profile main --partner-profile partner --region eu-west-1
```
```powershell
.\bootstrap\bootstrap.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1
```
Ouvrir ensuite `generated/demo-links.md` : il contient les liens **Switch role** (une couleur par persona) et les **liens console directs** vers chaque access point, déjà positionnés sur le bon dossier. Le garder sur un second écran.

## La démo (~17 min)

### 1. Le data lake... et le Far West (2 min)
Compte 1, avec votre propre identité : S3 > bucket `quick-demo-datalake-...`. Montrer les trois dossiers (`marketing/`, `finance/`, `transalp/`) et les fichiers.

Passer en **Marketing**, ouvrir le lien *Bucket, finance/payroll/*, et ouvrir `2026-10-payroll-by-department.csv` : **le Marketing lit la masse salariale de toute l'entreprise.**

> **L'effet recherché :** un choc que tout le monde a déjà vu en vrai. Le rôle Marketing a `AmazonS3ReadOnlyAccess`, une politique gérée « inoffensive » très répandue. L'équipe data lake ne contrôle pas l'IAM des rôles de ses clients (et ne contrôlera pas du tout l'IAM d'un partenaire externe).
> 💬 *Leçon : le propriétaire des données doit se protéger **côté ressource**, quel que soit l'IAM de ses consommateurs. C'est ce qu'on va faire, sans toucher à un seul rôle client.*

### 2. Le bucket ne s'ouvre plus que par les access points (3 min)
Revenir à votre identité : bucket > **Permissions** > **Bucket policy** > Edit > coller `generated/1-bucket-policy.json`.

Deux instructions à expliquer :
- `GuardrailNoDirectAccessExceptDataAdmin` : **Deny** sur tout accès aux données qui ne passe pas par un access point du compte, sauf pour le rôle DataAdmin.
- `DelegateToAccessPointsOfThisAccount` : le bucket **délègue** la décision aux access points du compte (condition `s3:DataAccessPointAccount`).

Vérifier :
- **Marketing**, lien *Bucket, finance/payroll/* : **Access denied**. Sa politique IAM n'a pas changé : c'est le bucket qui refuse désormais.
- **DataAdmin**, lien *Bucket* : tout est visible. C'est le seul accès direct.

> 💬 *À partir de maintenant, même vous, administrateur du compte, ne pouvez plus lire les objets directement : le garde-fou n'épargne que DataAdmin. C'est le rôle « bris de glace » du data lake.*

### 3. Une porte par client interne (4 min)
S3 > **Access Points** > **Create access point** :
- Nom `marketing-ap`, source : **Choose a bucket in this account** > le bucket du data lake, origine réseau **Internet**, Block Public Access laissé activé.
- **Access point policy** : coller `generated/2-marketing-ap-policy.json` > **Create access point**.

Même chose pour `finance-ap` avec `3-finance-ap-policy.json`.

Lire la politique Marketing à l'écran :
- 2 **Allow** : le Marketing peut lister et lire (et déposer) **dans `marketing/`**.
- 3 **Deny** garde-fous : personne d'autre que le Marketing n'utilise cette porte ; rien en dehors de `marketing/`, ni objets ni listing.

> 💬 *Pourquoi des Deny ? Dans un même compte, une permission IAM suffit à elle seule pour passer une porte, et l'IAM du Marketing est large. Les garde-fous rendent la politique de l'access point décisive, quoi que dise l'IAM du client.*

Vérifier en tant que **Marketing** (liens de `demo-links.md`) :
- *marketing-ap, marketing/* : les fichiers du Marketing, qui s'ouvrent normalement. ✅
- *marketing-ap, root* : **Access denied**. Le Marketing ne voit même pas que d'autres dossiers existent. ✅
- *marketing-ap, finance/* : **Access denied** : bonne porte, mauvais dossier. ✅
- *finance-ap, finance/* : **Access denied** : pas sa porte. ✅
- *(Optionnel)* Déposer un fichier dans `marketing/` via l'access point, puis le montrer en tant que **DataAdmin** dans le bucket : un seul bucket, plusieurs portes.

### 4. Le client externe obtient sa propre porte (5 min)
**Compte 1** (data lake), votre identité : remplacer la bucket policy par `generated/5-bucket-policy-with-transalp.json`. Elle ajoute deux instructions : les access points **du compte 2** peuvent lire et déposer **uniquement dans `transalp/`**, et ne lister que ce dossier.

**Compte 2** (partenaire) : S3 > **Access Points** > **Create access point** :
- Nom `transalp-ap`, source **Specify a bucket in another account** : l'ID du compte 1 et le nom du bucket (les deux sont dans `demo-links.md`). Même Région que le bucket.
- **Access point policy** : coller `generated/4-transalp-ap-policy.json` > **Create access point**.

Faire remarquer la brièveté de la politique du partenaire : *« l'équipe TransAlp peut utiliser notre access point, pour tout ce qu'il y a derrière »*. Le partenaire ne connaît pas l'organisation du data lake, et n'a pas besoin de la connaître.

Vérifier en tant que **TransAlp** (switch role dans le compte 2) :
- *transalp-ap, transalp/* : livraisons et rapport de SLA. ✅
- *transalp-ap, finance/* : **Access denied**, décidé par la **bucket policy du compte 1**. ✅
- *(Optionnel)* Déposer un rapport de livraison dans `transalp/` : en tant que **DataAdmin** dans le compte 1, le fichier est là et appartient au compte du data lake (*Bucket owner enforced*).

> 💬 *Responsabilité partagée : le partenaire gère **qui, chez lui,** utilise sa porte (sa politique d'access point, son IAM). Le propriétaire des données garde la main sur **ce qu'il y a derrière la porte** (sa bucket policy). Aucun des deux n'a besoin de faire confiance à la configuration de l'autre.*

### 5. Conclusion (1 min)

| Couche | Appartient à | Décide |
|---|---|---|
| Politique IAM du rôle | le client (équipe interne ou partenaire) | ce que le client autorise à ses propres équipes |
| Politique de l'access point | le propriétaire de l'access point (le data lake pour les clients internes, le partenaire pour le sien) | qui utilise cette porte, pour quel dossier |
| Bucket policy | le data lake | quelles portes ouvrent le bucket et, pour un compte externe, quel dossier |

- Un nouveau client interne = un nouvel access point ; la bucket policy ne change pas.
- Un nouveau partenaire = son compte dans la bucket policy, limité à son dossier ; il crée son propre access point.
- Chaque access point a son propre nom, sa politique et son origine réseau (un access point peut être limité à un VPC).
- Pour auditer : **IAM Access Analyzer** signale le bucket comme partagé avec un compte externe.

## Variante optionnelle : l'erreur du « copier l'exemple de la doc » (+3 min)

À l'étape 4, coller `variant-bucket-policy-with-transalp-too-broad.json` **à la place** de `5-...`. Son instruction pour le partenaire est celle de l'exemple de la documentation AWS : les access points du compte 2 peuvent lire **tout le bucket**.

Puis, en tant que **TransAlp**, ouvrir *transalp-ap, finance/* : **le partenaire lit la masse salariale.**

> **L'effet recherché :** les apprenants s'attendent à ce que les access points isolent les clients. C'est le cas, mais la porte du partenaire appartient au partenaire. Sa politique d'access point et son IAM autorisent « tout ce qu'il y a derrière notre porte », ce qui est leur droit. La seule chose que le propriétaire des données contrôle, c'est sa bucket policy, et il y a délégué tout le bucket.
> Demander à la salle : *« À qui la faute, et qui peut corriger ? »* Seul le data lake le peut, dans sa bucket policy.

Correction : remplacer par `5-bucket-policy-with-transalp.json`, rafraîchir l'onglet TransAlp : **Access denied**.

> 💬 *Avec les access points cross-account, déléguer ne suffit pas : toujours limiter le compte externe à son dossier dans la bucket policy.*

## Dépannage

| Symptôme | Cause / correction |
|---|---|
| La bucket policy est refusée (*public policy*) | Block Public Access rejette une politique publique. Les politiques fournies accordent à des **comptes**, pas à `*`. Vérifier que vous avez collé le fichier de `generated/`, pas le modèle |
| Un lien direct vers un access point affiche une page d'erreur | Le format des URL de la console a pu changer. Ouvrir l'access point depuis S3 > Access Points, puis ajouter `&prefix=marketing/` dans la barre d'adresse |
| Un access point ouvert depuis S3 > Access Points affiche *Access denied*, même avec le bon rôle | Normal : la console l'ouvre à la racine, et la politique refuse de lister en dehors du dossier du client. Utiliser les liens de `demo-links.md`, qui pointent sur le bon dossier |
| Tout access point affiche *Networking error* ou *Unknown Error*. Dans la console du navigateur (F12) : requête CORS bloquée vers `...s3-accesspoint...`, code d'état `(null)` | Un antivirus filtre le web (testé avec Norton, moteur Avast WebShield) et classe les domaines `*.s3-accesspoint.<région>.amazonaws.com` comme malveillants. Pour les access points, la console appelle ce domaine directement depuis le navigateur, alors qu'elle passe par son propre backend pour les buckets. Désactiver l'antivirus ne suffit pas : ajouter une exception pour ces domaines dans la protection web, ou faire les vérifications dans CloudShell |
| Tout est refusé pour un rôle, même son propre dossier | Mauvaise Région dans la console, ou politique d'access point collée avant le remplacement des variables (coller depuis `generated/`) |
| *Switch role* échoue | L'utilisateur root ne peut pas changer de rôle ; l'identité doit avoir `sts:AssumeRole` sur les rôles `QuickDemo-*` |
| Certains panneaux de la console affichent *Insufficient permissions* | Normal : les rôles clients n'ont pas toutes les permissions de lecture utilisées par la console. Seule la liste des objets compte |
| Bootstrap : chargement refusé | La bucket policy de la démo est déjà appliquée (son garde-fou vous bloque aussi). Lancer le nettoyage, ou supprimer la bucket policy |
| TransAlp voit `finance/` | La politique de la variante est encore appliquée : coller `5-bucket-policy-with-transalp.json` |
| Nettoyage : la pile ne se supprime pas | Il reste un access point ou un objet : relancer le script de nettoyage (il supprime d'abord les access points des deux comptes) |

## Checklist de répétition

- [ ] Dérouler toute la démo, puis `verify.sh` / `verify.ps1` : **18 PASS** (13 sans compte partenaire).
- [ ] Les **liens directs vers les access points** de `demo-links.md` ouvrent bien le bon dossier (format d'URL de la console à confirmer).
- [ ] Compte 2 : l'option **Specify a bucket in another account** est bien présente dans *Create access point*.
- [ ] Les bucket policies sont acceptées avec Block Public Access activé.
- [ ] Multi-session support : un onglet par persona fonctionne avec votre identité console.
- [ ] Les dépôts optionnels via les access points (Marketing, TransAlp) fonctionnent dans la console.
- [ ] Timing : environ 17 minutes, 20 avec la variante.

## Coût et nettoyage

Quelques Ko dans S3 et des access points (gratuits) : quelques centimes au plus.

```bash
./bootstrap/cleanup.sh --datalake-profile main --partner-profile partner --region eu-west-1
```
```powershell
.\bootstrap\cleanup.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1
```
Le script supprime les access points des **deux** comptes, la bucket policy (dont le garde-fou bloquerait le vidage du bucket), les objets, les piles et `generated/`.
