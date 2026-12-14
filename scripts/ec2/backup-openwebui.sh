#!/bin/bash
# Sauvegarde Open WebUI vers S3.
#  1. Copie COHÉRENTE des bases SQLite (API backup de SQLite, possible pendant que le conteneur tourne)
#     -> s3://<bucket>/backups/consistent/  (webui.db et chroma.sqlite3 autonomes, sans -wal/-shm)
#  2. Synchronisation brute du volume (fichiers, caches, uploads)  -> s3://<bucket>/backups/latest/
# Configuration : /etc/openwebui-backup.conf  (BUCKET_NAME=..., REGION=...)
# Journal : journalctl -t openwebui-backup   ·   Code de sortie : 0 = OK, 1 = échec partiel, 2 = config
set -uo pipefail

CONF=/etc/openwebui-backup.conf
[ -r "$CONF" ] && . "$CONF"
REGION="${REGION:-eu-north-1}"
DATA="${DATA:-/var/lib/docker/volumes/open-webui/_data}"
STAGE=/var/tmp/openwebui-backup

log() { echo "$*"; logger -t openwebui-backup -- "$*"; }

if [ -z "${BUCKET_NAME:-}" ]; then log "ERREUR : BUCKET_NAME non défini dans $CONF"; exit 2; fi
DEST="s3://$BUCKET_NAME/backups"
rc=0
start=$(date +%s)
log "Début de la sauvegarde vers $DEST"

# 1. Snapshot cohérent des bases SQLite
rm -rf "$STAGE" && mkdir -p "$STAGE/vector_db"
if python3 - "$DATA" "$STAGE" <<'EOF'
import os, sqlite3, sys
src, dst = sys.argv[1], sys.argv[2]
status = 0
for rel in ("webui.db", "vector_db/chroma.sqlite3"):
    s = os.path.join(src, rel)
    if not os.path.exists(s):
        print(f"{rel} : absent, ignoré"); continue
    d = os.path.join(dst, rel)
    a = sqlite3.connect(s, timeout=30)
    b = sqlite3.connect(d)
    a.backup(b); b.close(); a.close()
    check = sqlite3.connect(d).execute("pragma integrity_check").fetchone()[0]
    print(f"{rel} : {os.path.getsize(d)} octets, integrity_check={check}")
    if check != "ok": status = 1
sys.exit(status)
EOF
then
  for f in webui.db vector_db/chroma.sqlite3; do
    [ -f "$STAGE/$f" ] || continue
    if aws s3 cp "$STAGE/$f" "$DEST/consistent/$f" --region "$REGION" --only-show-errors; then
      log "Snapshot cohérent envoyé : consistent/$f"
    else
      log "ERREUR : envoi de consistent/$f"; rc=1
    fi
  done
else
  log "ERREUR : snapshot SQLite impossible ou base corrompue"; rc=1
fi
rm -rf "$STAGE"

# 2. Synchronisation brute du volume (comportement historique)
if aws s3 sync "$DATA" "$DEST/latest/" --region "$REGION" --only-show-errors; then
  log "Synchronisation du volume vers latest/ terminée"
else
  log "ERREUR : synchronisation du volume"; rc=1
fi

log "Fin de la sauvegarde (code $rc, $(( $(date +%s) - start )) s)"
exit $rc
