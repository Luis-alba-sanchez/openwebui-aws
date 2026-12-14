# Runbook – Open WebUI sur AWS

Instance `<INSTANCE_ID>` · région `eu-north-1` · bucket `<BACKUP_BUCKET>` · profil CLI `default` (`<IAM_USER>`). Les valeurs réelles sont dans `config.local.ps1` (non versionné).

> Ouvrir un shell sur l'instance (pas de SSH) : `aws ssm start-session --target <INSTANCE_ID>`, puis `sudo -i`.

## 1. Démarrer

1. Lancer `scripts\openwebui-manager.ps1` → **option 1**. Le script démarre l'EC2, attend `running`, attend que SSM soit `Online`, ouvre le navigateur sur `http://localhost:8080` puis lance le tunnel. **Ne pas fermer la fenêtre.**
2. Compter ~1 min pour l'instance et SSM, puis **30 à 60 s de plus** pour qu'Open WebUI réponde. Une page blanche ou une erreur dans les premières secondes est normale : rafraîchir.
3. Si l'instance tourne déjà : **option 2** (tunnel seul).

## 2. Vérifier

| Vérification | Commande (PowerShell sur le PC) | Attendu |
|---|---|---|
| EC2 + SSM | script → option 4 | `running` / `Online` |
| Open WebUI | `Invoke-WebRequest http://localhost:8080/health -UseBasicParsing` | `200 {"status":true}` |
| Version | `(Invoke-WebRequest http://localhost:8080/api/version -UseBasicParsing).Content` | `0.11.3` |
| Conteneurs | shell SSM : `docker ps` | `open-webui` et `bedrock-gateway` **healthy** |
| Passerelle depuis Open WebUI | shell SSM : `docker exec open-webui python3 -c "import urllib.request;print(urllib.request.urlopen('http://bedrock-gateway:8080/health').status)"` | `200` |
| Modèles | Open WebUI → sélecteur de modèle | Nova Pro, Nova 2 Lite, gpt-oss-20b (+ Claude si débloqué) |
| Mémoire | shell SSM : `free -m` | swap présent (2 Gio) |

## 3. Arrêter (et sauvegarder)

1. Script → **option 3**. L'arrêt déclenche `openwebui-backup.service`, qui fait un `aws s3 sync` du volume vers `s3://<BACKUP_BUCKET>/backups/latest/`.
2. Fermer la fenêtre du tunnel (Ctrl+C).
3. Vérifier la sauvegarde. `<IAM_USER>` n'a pas de droits S3 : passer par la **console S3** ou un profil admin.
   - Console S3 → bucket → `backups/latest/` → la date de `webui.db` doit correspondre à l'arrêt.
   - Activer **« Show versions »** pour voir l'historique : chaque arrêt crée une nouvelle version des fichiers modifiés.
   - En CLI (profil admin) : `aws s3api list-object-versions --bucket <BACKUP_BUCKET> --prefix backups/latest/webui.db --query "Versions[].[LastModified,VersionId,IsLatest]" --output table`

## 4. Restaurer depuis S3

À faire **instance démarrée**, dans un shell SSM en root. Le rôle de l'instance peut lire `backups/latest/` et `backups/archive/`.

### 4a. Restaurer la dernière sauvegarde

> **Recommandé depuis le 14/12 :** utiliser `backups/consistent/webui.db` et `backups/consistent/vector_db/chroma.sqlite3`. Ce sont des copies cohérentes et autonomes : **ne pas** restaurer de `-wal`/`-shm` avec elles, et supprimer les `webui.db-wal`/`-shm` présents dans le volume avant de démarrer. La procédure ci-dessous, à partir de `latest/`, reste valable.

```bash
docker stop open-webui
V=/var/lib/docker/volumes/open-webui/_data
cp -a $V /root/open-webui-avant-restauration-$(date +%Y%m%d_%H%M)   # filet de sécurité local
B=s3://<BACKUP_BUCKET>
for f in webui.db webui.db-wal webui.db-shm vector_db/chroma.sqlite3; do
  aws s3 cp $B/backups/latest/$f $V/$f --region eu-north-1
done
docker start open-webui && sleep 40 && curl -s localhost:8080/health
```
*(Les trois fichiers `webui.db*` vont ensemble. Pour tout restaurer, caches compris : `aws s3 sync $B/backups/latest/ $V/`.)*

### 4b. Restaurer une copie datée
Même procédure, avec `backups/archive/2026-09-12_1657UTC/` à la place de `backups/latest/`.

### 4c. Restaurer une version antérieure (versioning)
Le rôle de l'instance **n'a pas** `s3:GetObjectVersion`. Deux possibilités :
- **Console** (compte admin) : S3 → `backups/latest/webui.db` → onglet *Versions* → choisir la version → *Download*. Faire pareil pour `-wal` et `-shm` **de la même date**. Ensuite, soit copier ces fichiers dans `backups/archive/<date>/` et appliquer 4b, soit choisir *Copy* sur la version pour en refaire la version courante, puis appliquer 4a.
- **CLI admin** : `aws s3api get-object --bucket <BACKUP_BUCKET> --key backups/latest/webui.db --version-id <ID> webui.db`
- Amélioration à envisager : ajouter `s3:GetObjectVersion` et `s3:ListBucketVersions` à la politique inline du rôle.

### 4d. Reconstruction complète (instance perdue)
Recréer l'instance (cf. [architecture.md](architecture.md), étapes 3 à 5), lancer le `docker run` documenté, appliquer 4a, puis réinstaller la passerelle (§ 5) et reconfigurer la connexion dans l'interface.

## 5. Réinstaller ou mettre à jour la passerelle Bedrock

1. Copier `scripts\ec2\install-gateway.sh` sur l'instance, ou le coller dans un shell SSM, puis `sudo bash install-gateway.sh`.
2. Le script est idempotent : swap, build de l'image arm64 (commit figé, modifiable par `BAG_COMMIT=…`), clé conservée si `/etc/openwebui-gateway/env` existe déjà, recréation du conteneur, liaison d'`open-webui` au réseau `owui-net`.
3. Clé à saisir dans Open WebUI : `scripts\show-gateway-key.ps1`.
4. Nouvelle clé : supprimer `/etc/openwebui-gateway/env`, relancer le script, puis mettre à jour la connexion dans *Admin → Connexions* **et** *Admin → Documents*.

## 6. Dépannage

| Symptôme | Cause probable | Action |
|---|---|---|
| Option 1 : « L'agent SSM n'a pas répondu » | Démarrage lent, ou instance sans sortie Internet | Attendre 1 min, puis option 4 et option 2. Vérifier dans la console EC2 que l'instance a une IP publique (le sous-réseau doit garder l'auto-assignation). |
| `TargetNotConnected` à l'ouverture du tunnel | SSM pas encore Online | Réessayer dans 30 s. |
| `localhost:8080` ne répond pas | Open WebUI encore en démarrage (~30–60 s), tunnel fermé, ou port 8080 déjà pris sur le PC | Attendre, relancer l'option 2, vérifier `Get-NetTCPConnection -LocalPort 8080`. |
| Modèles absents ou erreur 401 dans Open WebUI | Mauvaise clé de passerelle, ou ancienne connexion `bedrock-mantle` (clé expirée) encore active | Désactiver l'ancienne connexion, ressaisir la clé (`show-gateway-key.ps1`), bouton ⟳. |
| Erreur 500 « Model use case details have not been submitted » | Formulaire Anthropic non soumis pour le compte | Console Bedrock (eu-north-1) → Playground → choisir un modèle Anthropic → remplir *Submit use case details* (ou page *Model access*). Attendre ~15 min. Repli : Nova Pro. |
| Erreur 500 « not available for this account » | Modèle non ouvert à ce compte (Claude 5.x, Opus 4.8, GPT-6…) | Ne garder que les modèles validés dans les *Model IDs* de la connexion. |
| RAG : erreur à l'indexation | Embedding Batch Size > 1 avec Titan | *Admin → Documents* : Batch Size = 1. |
| Réponses lentes / conteneur redémarré | Mémoire saturée (2 Gio) | `free -m`, `docker stats --no-stream`. Vérifier que le swap est actif (`swapon --show`). |
| Coûts inattendus | Instance oubliée allumée | Option 4, puis option 3. Créer un budget AWS avec alerte. |
