#!/bin/bash
# Installe Bedrock Access Gateway (aws-samples) sur l'instance Open WebUI.
# - Passerelle OpenAI-compatible qui appelle Bedrock avec le rôle IAM de l'EC2 (aucune clé AWS).
# - Conteneur "bedrock-gateway" sur un réseau Docker privé "owui-net", sans port publié sur l'hôte.
# - Open WebUI y accède via http://bedrock-gateway:8080/api/v1
# Idempotent : peut être relancé. À exécuter en root (ex. via SSM Run Command).
set -euo pipefail

BAG_COMMIT="${BAG_COMMIT:-144c4bcb866d247dc1cef5b7c5d4cbea8bc7d633}"   # aws-samples/bedrock-access-gateway, 04/09/2026
SRC_DIR=/opt/bedrock-access-gateway-src
CONF_DIR=/etc/openwebui-gateway
ENV_FILE=$CONF_DIR/env
IMAGE=bedrock-access-gateway:local
NET=owui-net
REGION=eu-north-1

echo "== 1. Swap 2 Gio"
if ! swapon --show | grep -q /swapfile; then
  [ -f /swapfile ] || { dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none; chmod 600 /swapfile; mkswap /swapfile >/dev/null; }
  swapon /swapfile
fi
grep -q '^/swapfile ' /etc/fstab || echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
free -m | grep -i swap

echo "== 2. Sources (commit $BAG_COMMIT)"
rm -rf "$SRC_DIR" && mkdir -p "$SRC_DIR"
curl -sSL "https://codeload.github.com/aws-samples/bedrock-access-gateway/tar.gz/$BAG_COMMIT" | tar xz --strip-components=1 -C "$SRC_DIR"

echo "== 3. Build de l'image arm64"
docker build -q -f "$SRC_DIR/src/Dockerfile_ecs" -t "$IMAGE" "$SRC_DIR/src"

echo "== 4. Clé API de la passerelle (générée une fois, conservée uniquement sur l'instance)"
mkdir -p "$CONF_DIR" && chmod 700 "$CONF_DIR"
if [ ! -s "$ENV_FILE" ]; then
  umask 077
  cat > "$ENV_FILE" <<EOF
API_KEY=$(openssl rand -hex 32)
AWS_REGION=$REGION
DEFAULT_MODEL=eu.anthropic.claude-sonnet-4-6
DEFAULT_EMBEDDING_MODEL=amazon.titan-embed-text-v2:0
ENABLE_CROSS_REGION_INFERENCE=true
ENABLE_APPLICATION_INFERENCE_PROFILES=false
ENABLE_IMAGE_URL_FETCH=false
EOF
fi
chmod 600 "$ENV_FILE"

echo "== 5. Réseau Docker privé et conteneur"
docker network inspect "$NET" >/dev/null 2>&1 || docker network create "$NET" >/dev/null
docker rm -f bedrock-gateway >/dev/null 2>&1 || true
docker run -d --name bedrock-gateway --restart always \
  --network "$NET" --env-file "$ENV_FILE" \
  --memory 512m --log-opt max-size=10m --log-opt max-file=3 \
  "$IMAGE" >/dev/null
# Relie Open WebUI au réseau privé (sans recréer son conteneur)
docker inspect -f '{{json .NetworkSettings.Networks}}' open-webui | grep -q "\"$NET\"" || docker network connect "$NET" open-webui

echo "== 6. Attente de la passerelle"
for i in $(seq 1 30); do
  s=$(docker inspect -f '{{.State.Health.Status}}' bedrock-gateway 2>/dev/null || true)
  [ "$s" = healthy ] && break; sleep 3
done
docker ps --filter name=bedrock-gateway --format '{{.Names}} {{.Status}}'
