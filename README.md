# Open WebUI sur AWS (EC2 Graviton + Amazon Bedrock)

> **EN – Summary.** A personal, low-cost self-hosted [Open WebUI](https://github.com/open-webui/open-webui) on a single AWS EC2 Graviton instance (eu-north-1), built as hands-on practice for the AWS Solutions Architect Associate (SAA-C03). Access is through SSM Session Manager port forwarding (no inbound admin port). Models (Amazon Nova, gpt-oss, optionally Claude) and RAG embeddings (Titan Text v2) are served by Amazon Bedrock through an OpenAI-compatible gateway that uses the instance IAM role (no static AWS keys). Data is backed up to a versioned S3 bucket on shutdown. Cost while stopped: about **$2/month**. This is a learning project, not a production deployment.

Projet personnel de mise en pratique de la certification **AWS Solutions Architect – Associate (SAA-C03)** : un assistant IA privé (chat + RAG sur mes documents) hébergé sur AWS, accessible uniquement depuis mon poste, et qui ne coûte presque rien quand il est éteint.

## Architecture

```mermaid
flowchart LR
  PC["PC<br/>openwebui-manager.ps1<br/>localhost:8080"] -- "tunnel SSM (HTTPS sortant)" --> SSM["Session Manager"]
  SSM <--> EC2
  subgraph VPC["VPC 10.0.0.0/16 – sous-réseau public + Internet Gateway"]
    subgraph EC2["EC2 t4g.small · Amazon Linux 2023 arm64 · IMDSv2 · rôle IAM"]
      OW["open-webui :8080"] -- "réseau Docker privé" --> GW["bedrock-gateway"]
    end
  end
  GW -- "rôle IAM (identifiants temporaires)" --> BR["Amazon Bedrock<br/>Nova · gpt-oss · Claude · Titan Embed v2"]
  EC2 -- "à l'arrêt : aws s3 sync" --> S3["S3 versionné<br/>SSE-S3 · accès public bloqué"]
```

Détails, étapes de construction et compromis : [docs/architecture.md](docs/architecture.md).

## Ce que fait réellement le projet

- **Accès sans port d'administration ouvert** : tunnel *SSM Session Manager* (port forwarding `8080`) depuis le PC. Pas de SSH ni de 8080 exposés ; l'accès est contrôlé par IAM.
- **IP publique dynamique assumée** : le sous-réseau est public, avec une sortie via l'Internet Gateway (vers SSM, Bedrock et S3). Pas de NAT Gateway (~35 $/mois même éteinte). Le Security Group n'autorise aucune connexion d'administration entrante.
- **Modèles via Amazon Bedrock** : passerelle [Bedrock Access Gateway](https://github.com/aws-samples/bedrock-access-gateway) (API compatible OpenAI) dans un conteneur, qui utilise le **rôle IAM de l'instance** via IMDSv2. Aucune clé AWS dans l'application. Modèles testés : Amazon Nova Pro, Nova 2 Lite, gpt-oss-20b, Claude Haiku 4.5. Claude demande en plus le formulaire Anthropic « use case details » côté compte.
- **RAG** : *Connaissances* Open WebUI, embeddings **Amazon Titan Text Embeddings v2** via la passerelle, index Chroma local.
- **Sauvegarde** : service systemd exécuté à l'arrêt, **avant** Docker et le réseau. Il fait une copie cohérente des bases SQLite (API backup + contrôle d'intégrité) et un `aws s3 sync` du volume, vers un bucket S3 **versionné**, chiffré (SSE-S3), accès public bloqué.
- **Démarrage/arrêt en un clic** : [scripts/openwebui-manager.ps1](scripts/openwebui-manager.ps1). Il démarre l'EC2, attend SSM, ouvre le tunnel et le navigateur ; il sait aussi arrêter l'instance (ce qui déclenche la sauvegarde) et afficher le statut.
- **Petite instance** : `t4g.small` Graviton (2 vCPU, 2 Gio) + 2 Gio de swap.

## Coûts réels

Relevé Cost Explorer (USD, région eu-north-1), instance arrêtée la plupart du temps :

| Poste | Sept. 2026 | Oct. 2026 | Nov. 2026 |
|---|---|---|---|
| EBS gp3 20 Gio | 1,25 | 1,67 | 1,67 |
| IPv4 publique (pendant le fonctionnement) | 0,40 | – | – |
| S3 (~2 Gio) | 0,03 | 0,05 | 0,05 |
| Bedrock | < 0,01 | – | – |
| Calcul t4g.small | 0 (offre gratuite t4g) | – | – |
| **Total hors taxes** | **≈ 1,68** | **≈ 1,72** | **≈ 1,72** |

Allumée : + 0,005 $/h pour l'IP publique, + la consommation Bedrock (quelques centimes par session de test). Le calcul est gratuit tant que l'offre t4g s'applique.

## Démarrage rapide

Prérequis : AWS CLI v2, [Session Manager Plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html), un utilisateur IAM avec les droits de [iam/](iam/).

```powershell
Copy-Item config.example.ps1 config.local.ps1   # puis renseigner <INSTANCE_ID> et la région
.\scripts\openwebui-manager.ps1                # 1 = démarrer + tunnel, 3 = arrêter (+ sauvegarde S3)
.\scripts\show-gateway-key.ps1                 # clé de la passerelle à saisir dans Open WebUI
```

Côté instance : Docker + conteneur Open WebUI (cf. [architecture](docs/architecture.md#étape-5--docker-et-open-webui-0909-2103--2325-utc)), puis :

```bash
sudo bash scripts/ec2/install-gateway.sh   # passerelle Bedrock + swap (idempotent)
```

## Contenu du dépôt

```
├── config.example.ps1          # modèle de configuration (config.local.ps1 est ignoré)
├── docs/
│   ├── architecture.md         # schéma, étapes de construction, choix et compromis (SAA-C03)
│   ├── runbook.md              # démarrer, vérifier, arrêter, restaurer, dépanner
│   ├── passerelle-bedrock.md   # passerelle IAM : choix, tests, configuration d'Open WebUI
│   ├── demo.md                 # scénario de démonstration de 10 min
│   └── ameliorations.md        # revue critique : statut des 10 points et procédures console
├── iam/                        # politiques JSON (en place et recommandées)
└── scripts/
    ├── openwebui-manager.ps1   # gestion on/off + tunnel SSM
    ├── show-gateway-key.ps1    # affiche la clé de la passerelle (sans l'écrire sur disque)
    └── ec2/                    # scripts installés sur l'instance (sauvegarde, passerelle)
```

## Limites connues

- **Une seule instance, une seule AZ, un seul utilisateur** : pas de haute disponibilité.
- **RPO = dernier arrêt propre** : en cas de crash, les modifications depuis le dernier arrêt sont perdues. Depuis le 14/12, la sauvegarde produit aussi une copie cohérente et vérifiée des bases SQLite (`backups/consistent/`).
- La sauvegarde inclut ~2 Gio de caches de modèles qui pourraient être exclus.
- Le rôle de l'instance a encore `AmazonBedrockFullAccess` : une [politique de moindre privilège](iam/role-ec2-bedrock-least-privilege.json) est proposée, mais pas encore appliquée.
- Volume EBS non chiffré. Image Open WebUI sur le tag `main` (non figée).
- Restaurer une version S3 antérieure demande la console ou un profil admin (droits `GetObjectVersion` absents du rôle).
- Infrastructure créée à la main dans la console (pas encore d'IaC).

## Pistes d'amélioration

- Infrastructure as Code (CloudFormation ou Terraform) dans `infra/`.
- Sauvegarde périodique (timer systemd) en plus de l'arrêt, exclusion des caches, règle lifecycle S3 sur les versions non courantes, AWS Backup pour l'EBS (voir [docs/ameliorations.md](docs/ameliorations.md)).
- Politiques IAM de moindre privilège ([iam/](iam/)), chiffrement EBS, budget AWS avec alerte.
- Version multi-utilisateurs : ALB + HTTPS (ACM) + Cognito/OIDC, RDS PostgreSQL, sous-réseaux privés + VPC endpoints.

## Licence

[MIT](LICENSE) – projet d'apprentissage, fourni sans garantie.
