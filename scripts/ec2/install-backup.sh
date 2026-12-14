#!/bin/bash
# Installe (ou met à jour) la sauvegarde Open WebUI -> S3 sur l'instance. Idempotent, à lancer en root.
# Usage : BUCKET_NAME=<BACKUP_BUCKET> bash install-backup.sh   (les deux fichiers doivent être dans le même dossier)
set -euo pipefail
cd "$(dirname "$0")"
TS=$(date +%Y%m%d_%H%M%S)

# Copies de sécurité des versions en place
for f in /usr/local/bin/backup-openwebui.sh /etc/systemd/system/openwebui-backup.service; do
  [ -f "$f" ] && cp -a "$f" "$f.bak-$TS" && echo "sauvegarde de l'existant : $f.bak-$TS"
done

if [ ! -f /etc/openwebui-backup.conf ]; then
  : "${BUCKET_NAME:?Indiquez BUCKET_NAME=... (première installation)}"
  printf 'BUCKET_NAME=%s\nREGION=%s\n' "$BUCKET_NAME" "${REGION:-eu-north-1}" > /etc/openwebui-backup.conf
  chmod 644 /etc/openwebui-backup.conf
fi

install -m 755 backup-openwebui.sh /usr/local/bin/backup-openwebui.sh
# L'ancienne unité était rattachée à shutdown.target : on retire ces liens avant de réactiver
systemctl disable openwebui-backup.service >/dev/null 2>&1 || true
install -m 644 openwebui-backup.service /etc/systemd/system/openwebui-backup.service
systemctl daemon-reload
systemctl enable openwebui-backup.service
systemctl start openwebui-backup.service   # "active (exited)" : la sauvegarde s'exécutera à son arrêt
systemctl is-active openwebui-backup.service
