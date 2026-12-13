# Passerelle Bedrock (rôle IAM) – 13/12/2026

## Choix

**Bedrock Access Gateway** (projet open source `aws-samples/bedrock-access-gateway`, commit `144c4bc` du 04/09/2026), construit en image arm64 sur l'instance à partir de `src/Dockerfile_ecs`.

- C'est une API compatible OpenAI (`/api/v1/models`, `/chat/completions`, `/embeddings`) qui appelle Bedrock avec les **identifiants temporaires du rôle `Role-EC2-OpenWebUI`**, obtenus via IMDSv2 (hop limit 2, déjà compatible avec Docker). Il n'y a **plus aucune clé AWS** à gérer.
- Elle remplace la connexion `bedrock-mantle`, qui reposait sur une clé court terme (expirée) et qui ne donnait accès qu'aux modèles gpt-oss.
- Elle est légère : environ 110 Mio de RAM.

## Architecture

```
PC ──tunnel SSM──► EC2 :8080 ──► conteneur open-webui ──(réseau docker privé owui-net)──► conteneur bedrock-gateway :8080 ──(rôle IAM)──► Bedrock eu-north-1
```

| Élément | Valeur |
|---|---|
| Conteneur | `bedrock-gateway`, image `bedrock-access-gateway:local`, `restart=always`, mémoire limitée à 512 Mio, logs plafonnés à 3 × 10 Mo |
| Réseau | réseau Docker `owui-net`, **aucun port publié sur l'hôte**, SG inchangé |
| Open WebUI | relié à `owui-net` par `docker network connect`, sans être recréé ; il reste aussi sur `bridge` |
| URL interne | **`http://bedrock-gateway:8080/api/v1`** |
| Configuration | `/etc/openwebui-gateway/env` (root, 600) : `API_KEY` (aléatoire, 64 caractères hexadécimaux), `AWS_REGION=eu-north-1`, `DEFAULT_MODEL=eu.anthropic.claude-sonnet-4-6`, `DEFAULT_EMBEDDING_MODEL=amazon.titan-embed-text-v2:0`, `ENABLE_IMAGE_URL_FETCH=false` |
| Swap | `/swapfile` de 2 Gio, déclaré dans `/etc/fstab` |
| Script reproductible | `scripts\ec2\install-gateway.sh` (idempotent, à lancer en root, par exemple via SSM Run Command) |
| Afficher la clé | `scripts\show-gateway-key.ps1` (affichage à l'écran seulement, rien n'est écrit en local) |

## Tests (depuis le conteneur open-webui)

| Test | Résultat |
|---|---|
| `GET /models` | ✅ 200, 75 modèles (dont tous les profils Claude `eu.` et `global.`) |
| `GET /models` avec une mauvaise clé | ✅ 401 |
| Chat `openai.gpt-oss-20b-1:0` | ✅ « OK » (≈ 250 ms) |
| Chat `eu.amazon.nova-2-lite-v1:0` / `eu.amazon.nova-pro-v1:0` | ✅ « OK » |
| Chat `eu.anthropic.claude-haiku-4-5…` / `claude-sonnet-4-6` | ❌ **`Model use case details have not been submitted for this account`** |
| Streaming | ✅ fonctionne au niveau HTTP (testé sur un modèle bloqué, d'où l'erreur renvoyée dans le flux) |
| Embeddings `amazon.titan-embed-text-v2:0` | ✅ 1 024 dimensions, **une seule entrée par requête** (lot de 1) |
| Embeddings Cohere v4 | ❌ la passerelle ne le supporte pas |
| Redémarrage du conteneur passerelle | ✅ revient `healthy`, Open WebUI la rejoint toujours (`restart=always`, Docker activé au boot, réseau persistant) |
| RAM | ~1 040 Mio utilisés sur 1 841 (open-webui ~770 Mio, passerelle ~110 Mio), 620 Mio disponibles, swap de 2 Gio libre |

### ⚠️ Blocage Claude : action de l'administrateur du compte

À 15:3x UTC, un appel direct à Claude Haiku 4.5 depuis l'instance avait fonctionné. À 16:01, **tous les appels Claude sont refusés**, y compris depuis la CLI de l'hôte, sans passer par la passerelle. Bedrock demande que le **formulaire « Anthropic use case details »** soit rempli pour ce compte. La passerelle n'y est pour rien.

Pour le remplir : console AWS → **Amazon Bedrock** (eu-north-1) → *Model catalog* → un modèle Anthropic (par ex. Claude Sonnet 4.6) → *Submit use case details*. L'accès est effectif environ 15 minutes après. Comme le compte appartient à une AWS Organization, c'est peut-être à l'administrateur de l'organisation de le faire.

En attendant, pour la démo : `eu.amazon.nova-pro-v1:0`, `eu.amazon.nova-2-lite-v1:0` et `openai.gpt-oss-20b-1:0` fonctionnent via la passerelle.

## À faire dans Open WebUI

1. Dans PowerShell : `.\scripts\show-gateway-key.ps1` pour afficher la clé de la passerelle.
2. **Admin → Paramètres → Connexions → API OpenAI** :
   - désactiver (ou supprimer) la connexion `https://bedrock-mantle.eu-north-1.api.aws/v1` ;
   - ajouter une connexion : URL `http://bedrock-gateway:8080/api/v1`, clé = la clé affichée. Dans *Model IDs*, on peut restreindre la liste, par exemple à `eu.anthropic.claude-sonnet-4-6`, `eu.anthropic.claude-haiku-4-5-20251001-v1:0`, `eu.amazon.nova-pro-v1:0`, `eu.amazon.nova-2-lite-v1:0` et `openai.gpt-oss-20b-1:0`, car 75 modèles, c'est beaucoup ;
   - vérifier la connexion avec le bouton ⟳, puis enregistrer.
3. **Admin → Paramètres → Documents** (embeddings, pour le RAG) :
   - *Embedding Model Engine* : **OpenAI** ;
   - URL `http://bedrock-gateway:8080/api/v1`, même clé ;
   - *Embedding Model* : `amazon.titan-embed-text-v2:0` ;
   - *Embedding Batch Size* : **1** (Titan n'accepte qu'un texte par requête) ;
   - enregistrer. Les documents déjà indexés avec all-MiniLM devront être **réindexés** (*Reindex knowledge base vectors*), mais la base de connaissances est vide aujourd'hui.
4. Dans un chat, choisir un modèle et tester.

## Revenir en arrière

```bash
docker rm -f bedrock-gateway
docker network disconnect owui-net open-webui
docker network rm owui-net
docker rmi bedrock-access-gateway:local
rm -rf /etc/openwebui-gateway /opt/bedrock-access-gateway-src
swapoff /swapfile && sed -i '\#^/swapfile #d' /etc/fstab && rm -f /swapfile
```
