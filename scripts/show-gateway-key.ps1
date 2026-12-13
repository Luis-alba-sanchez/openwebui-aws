<#
.SYNOPSIS
    Affiche (à l'écran uniquement) la clé API de la passerelle Bedrock stockée sur l'instance
    dans /etc/openwebui-gateway/env. Rien n'est écrit sur le disque local.
    Prérequis : instance démarrée, agent SSM Online, droits ssm:SendCommand pour l'utilisateur.
#>
$ConfigFile = Join-Path (Split-Path $PSScriptRoot -Parent) "config.local.ps1"
if (-not (Test-Path $ConfigFile)) { Write-Host "[ERREUR] config.local.ps1 introuvable (voir config.example.ps1)." -ForegroundColor Red; exit 1 }
. $ConfigFile

$id = aws ssm send-command --region $Region --instance-ids $InstanceId --document-name AWS-RunShellScript `
      --parameters 'commands=["grep ^API_KEY= /etc/openwebui-gateway/env | cut -d= -f2"]' `
      --query Command.CommandId --output text
do {
    Start-Sleep -Seconds 2
    $st = aws ssm get-command-invocation --region $Region --command-id $id --instance-id $InstanceId --query Status --output text 2>$null
} while ($st -in 'Pending', 'InProgress', 'Delayed', '', $null)

$key = (aws ssm get-command-invocation --region $Region --command-id $id --instance-id $InstanceId --query StandardOutputContent --output text).Trim()
Write-Host "URL de connexion (dans Open WebUI) : http://bedrock-gateway:8080/api/v1" -ForegroundColor Cyan
Write-Host "Clé API de la passerelle          : $key" -ForegroundColor Yellow
Write-Host "(copiez-la dans Admin > Paramètres > Connexions, puis fermez cette fenêtre)" -ForegroundColor Gray
