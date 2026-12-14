# Phase 5 – Améliorations

État au 14/12/2026. Contrainte : **rien ne doit casser la démo**. Chaque changement est testé et réversible ; les changements risqués sont planifiés **après la démo**.

## Les 10 points de la revue critique

| # | Point | Statut | Détail |
|---|---|---|---|
| 1 | Clé API Bedrock court terme expirée | ✅ Résolu | Passerelle Bedrock sur le rôle IAM ([passerelle-bedrock.md](passerelle-bedrock.md)) : plus aucune clé AWS dans l'application |
| 2 | Sauvegarde non cohérente (SQLite copié à chaud) | ✅ Fait (14/12) | `backup-openwebui.sh` v2 : snapshot via l'API backup de SQLite + `integrity_check` → `backups/consistent/`, journal (`journalctl -t openwebui-backup`), code de sortie. Le service s'exécute **avant** l'arrêt de Docker et du réseau (`ExecStop`, `After=docker.service network-online.target`). |
| 3 | Pas de versioning S3 | 🟡 Partiel | Versioning activé le 13/12. **Règle lifecycle à créer** : procédure (a) |
| 4 | Restauration jamais testée | ⏳ Après la démo | Procédure dans le [runbook](runbook.md#4-restaurer-depuis-s3), test complet prévu en (f) |
| 5 | IP publique (sous-réseau public) | ✅ Assumé | Choix de coût documenté (NAT ≈ 35 $/mois). SG fermé en entrée, sauf la règle 443 à supprimer : (e) |
| 6 | `AmazonBedrockFullAccess` sur le rôle | 🔧 Console | Remplacement par la politique de moindre privilège : procédure (c) |
| 7 | Clé d'accès `…2FEB` inutilisée | ✅ Fait (14/12) | Supprimée par Luis dans la console IAM |
| 8 | Image Open WebUI `:main` non épinglée | ⏳ Après la démo | (f) |
| 9 | Pas de budget, EBS non chiffré | 🔧 Console / ⏳ | Budget : (b). Chiffrement EBS après la démo : (f) |
| 10 | Script de démarrage fragile (attente fixe) | ✅ Fait (14/12) | `openwebui-manager.ps1` attend que `/health` réponde 200 (via SSM, 3 min max) avant d'ouvrir le navigateur. L'option 4 affiche aussi la santé d'Open WebUI. |

## Procédures console (compte administrateur)

### (a) Lifecycle S3 : expirer les versions non courantes après 30 jours
1. Console **S3** → bucket de sauvegarde → onglet **Management** → **Create lifecycle rule**.
2. Nom : `expire-old-versions`. Scope : **Limit the scope… using filters** → Prefix `backups/`.
3. Cocher **Permanently delete noncurrent versions of objects** → *Days after objects become noncurrent* : `30` (laisser *Number of newer versions to retain* vide).
4. Cocher aussi **Delete expired object delete markers or incomplete multipart uploads** → *Delete incomplete multipart uploads* : `7` jours.
5. Cocher l'accusé de lecture → **Create rule**.
   *Retour arrière : supprimer la règle. Aucun effet sur les versions courantes.*

### (b) Budget AWS 5 $/mois avec alertes
1. Console **Billing and Cost Management** → **Budgets** → **Create budget**.
2. **Use a template** → **Monthly cost budget**. Nom : `openwebui-5usd`. Montant : `5`. E-mail : ton adresse.
3. Le modèle crée des alertes à 85 % et 100 % (réel) et 100 % (prévision). Pour avoir **80 %** : **Customize (advanced)** → *Cost budget* → montant `5` → *Add alert threshold* : `80` % *Actual*, puis `100` % *Actual*, même e-mail.
4. **Create budget**. Les deux premiers budgets sont gratuits.

### (c) Remplacer `AmazonBedrockFullAccess` par la politique de moindre privilège
*À faire de préférence **après la démo**, ou au plus tard la veille, avec le test ci-dessous.*
1. Console **IAM** → **Roles** → `Role-EC2-OpenWebUI` → **Add permissions** → **Create inline policy** → onglet **JSON**.
2. Coller le contenu de [`iam/role-ec2-bedrock-least-privilege.json`](../iam/role-ec2-bedrock-least-privilege.json), en remplaçant `<REGION>` par `eu-north-1` et `<ACCOUNT_ID>` par le numéro du compte (affiché en haut à droite de la console). Nom : `policy-openwebui-bedrock-invoke` → **Create policy**.
3. **Ne pas encore retirer** `AmazonBedrockFullAccess`. Le faire ensuite : *Permissions* → cocher `AmazonBedrockFullAccess` → **Remove**.
4. **Tester tout de suite** (les droits IAM s'appliquent en quelques secondes) :
   - dans Open WebUI, un chat avec **Nova Pro**, puis **Nova 2 Lite** et **gpt-oss-20b** ;
   - un embedding Titan : *Espace de travail → Connaissances* → ajouter un petit fichier texte → l'indexation doit réussir ;
   - la liste des modèles s'affiche toujours.
5. **Retour arrière immédiat** si un test échoue : *Add permissions → Attach policies* → `AmazonBedrockFullAccess`.
   *Note : la politique proposée n'autorise que les modèles utilisés par la démo (Nova Pro, Nova 2 Lite, gpt-oss-20b, Titan v2, Claude Sonnet 4.6 / Haiku 4.5 via les profils `eu.`). Les autres modèles listés renverront « AccessDenied » : c'est l'effet voulu.*

### (d) Supprimer la clé d'accès inutilisée — ✅ fait le 14/12
1. Console **IAM** → **Users** → l'utilisateur du PC → onglet **Security credentials** → **Access keys**.
2. Vérifier que la clé `…2FEB` affiche *Last used : N/A* (et que **l'autre** clé est bien celle de la CLI : `aws configure list` montre sa terminaison).
3. **Actions → Deactivate**, puis **Actions → Delete** (confirmer en saisissant l'ID).

### (e) Supprimer la règle 443 du Security Group
1. Console **EC2** → **Security Groups** → `Instance-sg` → **Inbound rules** → **Edit inbound rules**.
2. Supprimer la ligne *HTTPS / TCP 443 / <MY_IP>/32* → **Save rules**.
3. Aucun effet sur l'accès : le tunnel SSM n'utilise aucune règle entrante. *Retour arrière : recréer la règle.*

### (f) Après la démo
- **Épingler Open WebUI** : recréer le conteneur avec `ghcr.io/open-webui/open-webui:v0.11.3` (mêmes options que dans [architecture.md](architecture.md#étape-5--docker-et-open-webui-0909-2103--2325-utc), même volume, réseau `owui-net`), après une sauvegarde manuelle (`sudo /usr/local/bin/backup-openwebui.sh`).
- **Chiffrer l'EBS** : instance arrêtée → **Snapshot** du volume racine → **Copy snapshot** avec *Encrypt this snapshot* (clé `aws/ebs`) → **Create volume** depuis la copie (même AZ) → détacher l'ancien volume, attacher le nouveau en `/dev/xvda` → démarrer → vérifier → supprimer l'ancien volume et les snapshots. Activer aussi *EC2 → Settings → EBS encryption → Always encrypt new volumes*.
- **Test de restauration complet** sur une instance jetable (ou en local) depuis `backups/consistent/`, en chronométrant le RTO.
- **Terraform** : décrire VPC, SG, rôle, instance et bucket dans `infra/`, puis importer les ressources existantes (`terraform import`).

## Tests du 14/12/2026

| Test | Résultat |
|---|---|
| `openwebui-manager.ps1` : attente de `/health` via SSM | ✅ Open WebUI détecté prêt (HTTP 200). Un bug de guillemets (PowerShell 5.1 + syntaxe abrégée de l'AWS CLI) a été corrigé pendant le test |
| Installation de la sauvegarde v2 | ✅ Copies `.bak-20261214_151905` de l'ancien script et de l'ancien service conservées. Unité `active (exited)`, rattachée à `multi-user.target` |
| Sauvegarde manuelle | ✅ Code 0 en 3 s. `integrity_check=ok` sur `webui.db` et `chroma.sqlite3`. Objets présents dans `consistent/` et `latest/` |
| Copie cohérente restaurable | ✅ Téléchargée et ouverte : intégrité OK, 1 utilisateur, 4 conversations, 1 Connaissance |
| Sauvegarde à l'arrêt | ✅ Arrêt demandé à 15:19:43 UTC, objets `consistent/` mis à jour à 15:19:47–48, Docker arrêté **après**, à 15:19:58 : l'ordre voulu est respecté |
| Application | ✅ `open-webui` et `bedrock-gateway` healthy, `/health` 200 |

## Déploiement de la sauvegarde v2 sur l'instance

```bash
# depuis un shell SSM, en root, dans un dossier contenant backup-openwebui.sh, openwebui-backup.service et install-backup.sh
BUCKET_NAME=<BACKUP_BUCKET> bash install-backup.sh     # garde des copies .bak-<date> de l'ancien script et de l'ancien service
/usr/local/bin/backup-openwebui.sh                     # test manuel
journalctl -t openwebui-backup -n 20
```
Retour arrière : restaurer les fichiers `.bak-<date>`, puis `systemctl disable openwebui-backup && systemctl daemon-reload && systemctl enable openwebui-backup`.
