# Architecture – Open WebUI sur AWS

*Architecture réelle (valeurs propres au compte remplacées par des `<PLACEHOLDERS>`), reconstituée le 13/12/2026 à partir de l'état observé : inventaire et journal de reconnexion (notes privées, non publiées), [passerelle](passerelle-bedrock.md). Région `eu-north-1` (Stockholm).*

## Vue d'ensemble

```mermaid
flowchart LR
  PC["PC Windows<br/>openwebui-manager.ps1<br/>navigateur → localhost:8080"]
  subgraph AWS["Compte AWS – eu-north-1"]
    SSM["AWS Systems Manager<br/>Session Manager"]
    subgraph VPC["VPC MyOpenWebUI-vpc 10.0.0.0/16"]
      IGW["Internet Gateway"]
      subgraph SUB["Sous-réseau public 10.0.1.0/24 (eu-north-1a)"]
        subgraph EC2["EC2 t4g.small – AL2023 arm64 – SG Instance-sg<br/>IP publique dynamique · IMDSv2 · rôle Role-EC2-OpenWebUI"]
          OW["Conteneur open-webui :8080<br/>volume open-webui (SQLite + Chroma)"]
          GW["Conteneur bedrock-gateway :8080<br/>(réseau privé owui-net)"]
          BK["systemd openwebui-backup<br/>(à l'arrêt)"]
        end
      end
    end
    BR["Amazon Bedrock<br/>Nova, gpt-oss, Claude*, Titan Embed v2"]
    S3["S3 bucket de sauvegarde<br/>versioning · SSE-S3 · accès public bloqué"]
  end
  PC -- "HTTPS 443 sortant (tunnel)" --> SSM
  SSM <-- "agent SSM (connexion sortante)" --> EC2
  OW -- "API OpenAI /api/v1" --> GW
  GW -- "Converse / InvokeModel (rôle IAM)" --> BR
  BK -- "aws s3 sync" --> S3
  EC2 --- IGW
```

Version texte :

```
PC ──(aws ssm start-session, port forwarding 8080)──► Session Manager ◄──(agent SSM, sortant)── EC2
                                                                                    │
            open-webui :8080 ──owui-net──► bedrock-gateway ──(rôle IAM)──► Bedrock  │ sortie Internet :
            volume open-webui ──(à l'arrêt : aws s3 sync)──► S3 (versionné)         │ IGW + IP publique dynamique
```

*Claude : modèles autorisés en IAM, mais bloqués tant que le formulaire « Anthropic use case details » n'est pas soumis (cf. runbook).*

## Composants

| Couche | Ressource | Configuration observée |
|---|---|---|
| Réseau | VPC `MyOpenWebUI-vpc` | `10.0.0.0/16`, créé avec l'assistant « VPC and more » |
| | Sous-réseau `MyOpenWebUI-subnet-public1-eu-north-1a` | `10.0.1.0/24`, `MapPublicIpOnLaunch=true` |
| | Table de routage `MyOpenWebUI-rtb-public` | `0.0.0.0/0 → igw-…` |
| | NAT / endpoints / EIP | aucun |
| Sécurité | SG `Instance-sg` | entrant : TCP 443 depuis une seule IP (/32) · sortant : tout |
| | Rôle `Role-EC2-OpenWebUI` | `AmazonSSMManagedInstanceCore`, `AmazonBedrockFullAccess`, inline S3 (Put/Get/List sur le bucket) |
| | Utilisateur `<IAM_USER>` | `AmazonSSMFullAccess` + inline : Describe EC2, Start/Stop limités à l'instance |
| Calcul | EC2 `<INSTANCE_ID>` | `t4g.small` (Graviton arm64, 2 vCPU, 2 Gio), AL2023, EBS gp3 20 Gio, IMDSv2 obligatoire (hop limit 2), swap 2 Gio |
| Application | Conteneur `open-webui` | image `ghcr.io/open-webui/open-webui:main` (v0.11.3), `-p 8080:8080`, `-v open-webui:/app/backend/data`, `--restart always` |
| | Conteneur `bedrock-gateway` | Bedrock Access Gateway (aws-samples), réseau `owui-net`, aucun port publié, `--restart always`, 512 Mio max |
| IA | Amazon Bedrock | chat : Nova Pro, Nova 2 Lite, gpt-oss-20b (+ Claude Sonnet 4.6 / Haiku 4.5 après le formulaire) · embeddings : Titan Text v2 |
| Données | Volume Docker `open-webui` | `webui.db` (SQLite), `vector_db/chroma.sqlite3`, caches de modèles |
| Sauvegarde | S3 `<BACKUP_BUCKET>` | `backups/latest/` (synchronisé à chaque arrêt), `backups/archive/…`, versioning activé le 13/12/2026 |

## Reconstitution des étapes de construction (septembre 2026)

La discussion Gemini (`notes/`) est un PDF de 15 pages en captures d'écran, sans texte exploitable. Les étapes ci-dessous sont **reconstituées à partir de la configuration observée** et des dates de création des ressources.

### Étape 1 – Réseau (≈ 08–09/09)
- Console VPC → **Create VPC → « VPC and more »**, nom `MyOpenWebUI`, CIDR `10.0.0.0/16`, 1 AZ (`eu-north-1a`), 1 sous-réseau public, **0 sous-réseau privé, NAT gateway : None, VPC endpoints : None**.
- Résultat : sous-réseau public `10.0.1.0/24` avec auto-assignation d'IP publique, route par défaut vers l'IGW.

### Étape 2 – Rôle IAM de l'instance (08/09, 13:54 UTC)
- IAM → Roles → *AWS service / EC2* → `Role-EC2-OpenWebUI`, avec les politiques `AmazonSSMManagedInstanceCore` (Session Manager) et `AmazonBedrockFullAccess` (appel des modèles).
- Ajouté après la création du bucket (11/09) : politique inline `policy-openwebui-s3-backup` (`s3:PutObject`, `s3:GetObject`, `s3:ListBucket` sur le bucket uniquement).

### Étape 3 – Instance EC2 (09/09, 09:26 UTC)
- AMI Amazon Linux 2023 **arm64**, type `t4g.small`, sous-réseau public, SG `Instance-sg`, profil d'instance `Role-EC2-OpenWebUI`, EBS gp3 20 Gio, **IMDSv2 required** (hop limit 2, nécessaire pour que les conteneurs Docker atteignent IMDS).
- Le SG n'ouvre que le 443 depuis l'IP personnelle (vestige probable d'un premier essai en accès direct). Le port 22 n'est **pas** ouvert, alors que `sshd` écoute.

### Étape 4 – Agent SSM
- Déjà installé sur AL2023 (aujourd'hui `amazon-ssm-agent 3.3.4624.0`). Il est enregistré grâce au rôle et à la sortie Internet par l'IGW.
- Côté PC : AWS CLI v2 + Session Manager Plugin, utilisateur IAM dédié `<IAM_USER>`.

### Étape 5 – Docker et Open WebUI (09/09, 21:03 → 23:25 UTC)
```bash
sudo dnf install -y docker && sudo systemctl enable --now docker
docker run -d --name open-webui --restart always \
  -p 8080:8080 -v open-webui:/app/backend/data \
  -e ENABLE_OPENAI_API=true \
  -e OPENAI_API_BASE_URL=https://bedrock-mantle.eu-north-1.api.aws/v1 \
  -e OPENAI_API_KEY=bedrock \
  ghcr.io/open-webui/open-webui:main
```
*(Options déduites de `docker inspect`. La clé d'environnement est une valeur factice : la vraie clé était saisie dans l'interface d'administration.)*

### Étape 6 – Connexion aux modèles (10–12/09)
- 1ʳᵉ version : endpoint compatible OpenAI **`bedrock-mantle`** avec une **clé API Bedrock court terme** (valable 12 h), saisie dans *Admin → Connexions*. Cela fonctionnait pour gpt-oss-20b, mais la clé a expiré le 12/09 à 23:41.
- **Version actuelle (13/12)** : passerelle `bedrock-gateway` sur le rôle IAM, URL `http://bedrock-gateway:8080/api/v1`, clé de passerelle locale à l'instance. Embeddings RAG : Titan Text v2 via la même passerelle.

### Étape 7 – Sauvegarde automatique (11/09)
- Bucket `<BACKUP_BUCKET>` (SSE-S3, Block Public Access).
- Script `/usr/local/bin/backup-openwebui.sh` (`aws s3 sync` du volume vers `backups/latest/`) et service systemd `openwebui-backup.service` exécuté **avant l'arrêt** (`Before=shutdown.target`). Les fichiers sont dans `scripts/ec2/`.
- Script PC `openwebui-manager.ps1` (12/09) : démarrer, tunnel, arrêter, statut.
- Ajouté le 13/12 : versioning S3, swap, passerelle.

## Choix et compromis

| Choix fait | Alternative | Pourquoi ce choix / limites | Domaine SAA-C03 |
|---|---|---|---|
| **Session Manager** (port forwarding) | SSH (port 22), ALB + HTTPS + Cognito | Aucun port entrant à ouvrir, pas de clé SSH, accès tracé et contrôlé par IAM. Limite : un seul utilisateur, il faut la CLI. Un ALB permettrait un accès multi-utilisateurs, mais coûte ~20 $/mois. | D1 Sécurité (accès sécurisé, moindre privilège) |
| **IP publique dynamique + IGW** | Sous-réseau privé + NAT Gateway ou VPC endpoints | Gratuit à l'arrêt, 0,005 $/h en marche. La NAT coûterait ~35 $/mois **même instance arrêtée**, et les endpoints Interface ~7 $/mois chacun. Compromis : l'instance a une IP publique, mais le SG ne laisse rien entrer (sauf 443 depuis 1 IP). | D4 Coûts · D1 Sécurité réseau |
| **SQLite dans un volume Docker + sync S3 à l'arrêt** | RDS PostgreSQL, EFS | Coût quasi nul, simple. Limites : RPO = dernier arrêt (rien en cas de crash), copie à chaud de la base, une seule AZ. RDS/EFS donneraient durabilité Multi-AZ et sauvegardes continues, pour un coût de 15 à 30 $/mois minimum. | D2 Résilience (sauvegarde/restauration, RPO/RTO) |
| **Versioning S3** | Copies datées par script | Protège contre l'écrasement à chaque arrêt. À compléter par une règle lifecycle qui expire les anciennes versions. | D2 Résilience · D4 Coûts |
| **Passerelle avec rôle IAM** | Clé API Bedrock (court ou long terme) | Pas de secret AWS statique : identifiants temporaires via IMDSv2, rotation automatique. Accès à tous les modèles Converse, dont Claude. Coût : un conteneur de plus (~110 Mio RAM) à maintenir. | D1 Sécurité (identifiants temporaires, rôles) |
| **t4g.small Graviton** | t3.small x86 | ~20 % moins cher à performance égale, couvert par l'offre gratuite t4g. Les images utilisées existent en arm64. Limite : 2 Gio de RAM, d'où le swap. | D3 Performance · D4 Coûts |
| **Arrêt quand inutilisé** (script) | Instance 24/7, Instance Scheduler | ~2 $/mois arrêtée au lieu de ~15 $/mois allumée en continu. Le démarrage prend ~1 min et Open WebUI ~30 s de plus. | D4 Coûts |
| **Région eu-north-1** | eu-west-3 (Paris) | Données en UE, prix bas, profils `eu.*` pour Claude. Une SCP de l'organisation bloque eu-central-1. | D1 Conformité · D4 Coûts |

## Points d'amélioration identifiés

- Réduire `AmazonBedrockFullAccess` à `bedrock:InvokeModel*`, `bedrock:Converse*`, `bedrock:List*`. Ajouter `s3:GetObjectVersion` et `s3:ListBucketVersions` pour pouvoir restaurer une version antérieure depuis l'instance.
- Sauvegarde cohérente : `sqlite3 .backup` avant le sync, exclusion des caches de modèles (~2 Gio), exécution périodique (cron/timer) en plus de l'arrêt.
- Lifecycle S3 sur les versions non courantes, budget AWS avec alerte, chiffrement EBS, suppression de la règle 443 si elle est inutile, `CORS_ALLOW_ORIGIN` restreint.
- Figer la version de l'image Open WebUI (tag `v0.11.3` plutôt que `main`).
- Infrastructure as Code (CloudFormation/Terraform) pour tout recréer à l'identique (dossier `infra/`).
