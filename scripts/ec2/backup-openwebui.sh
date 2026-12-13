#!/bin/bash
BUCKET_NAME="<BACKUP_BUCKET>"  # <--- Remplacez par le nom de votre bucket S3
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

echo "[$(date)] Début de la sauvegarde Open WebUI vers S3..."

# Synchronisation du dossier de données Docker vers S3
aws s3 sync /var/lib/docker/volumes/open-webui/_data s3://${BUCKET_NAME}/backups/latest/ --region eu-north-1

echo "[$(date)] Sauvegarde terminée avec succès !"