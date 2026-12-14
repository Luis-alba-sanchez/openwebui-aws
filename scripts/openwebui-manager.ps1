<#
.SYNOPSIS
    Script de gestion automatisee pour le projet Open WebUI sur AWS EC2.
    - Demarre/Arrete l'instance EC2 dans la region eu-north-1
    - Attend la connexion de l'agent SSM
    - Monte le tunnel SSM Port Forwarding vers localhost:8080
    - Ouvre automatiquement le navigateur web
#>

# Configuration propre au compte : config.local.ps1 a la racine du depot (non versionne).
# Copier config.example.ps1 vers config.local.ps1 et le completer.
$ConfigFile = Join-Path (Split-Path $PSScriptRoot -Parent) "config.local.ps1"
if (-not (Test-Path $ConfigFile)) {
    Write-Host "[ERREUR] $ConfigFile introuvable. Copiez config.example.ps1 en config.local.ps1 et renseignez-le." -ForegroundColor Red
    exit 1
}
. $ConfigFile

function Show-Menu {
    Clear-Host
    Write-Host "==================================================" -ForegroundColor Cyan
    Write-Host "     Open WebUI AWS - Gestionnaire On/Off        " -ForegroundColor Yellow
    Write-Host "==================================================" -ForegroundColor Cyan
    Write-Host " Instance ID : $InstanceId ($Region)" -ForegroundColor Gray
    Write-Host "--------------------------------------------------"
    Write-Host " 1. [START] Demarrer l'EC2 + Lancer le Tunnel + Ouvrir Navigateur" -ForegroundColor Green
    Write-Host " 2. [TUNNEL] Lancer uniquement le Tunnel SSM (si l'EC2 tourne deja)" -ForegroundColor Blue
    Write-Host " 3. [STOP]  Eteindre l'EC2 (DEclenche la sauvegarde S3)" -ForegroundColor Red
    Write-Host " 4. [STATUS] Afficher le statut actuel de l'instance et de l'agent SSM" -ForegroundColor Yellow
    Write-Host " 5. Quitter" -ForegroundColor White
    Write-Host "==================================================" -ForegroundColor Cyan
}

function Get-EC2Status {
    $status = aws ec2 describe-instances --instance-ids $InstanceId --region $Region --query "Reservations[0].Instances[0].State.Name" --output text 2>$null
    return $status
}

function Get-OpenWebUIHealth {
    # Interroge /health sur l'instance via SSM Run Command ; renvoie le code HTTP (ou "000")
    $cmdId = aws ssm send-command --instance-ids $InstanceId --region $Region --document-name AWS-RunShellScript `
        --parameters 'commands=curl -sf --max-time 5 http://localhost:8080/health >/dev/null && echo 200 || echo 000' `
        --query Command.CommandId --output text 2>$null
    if (-not $cmdId) { return "000" }
    for ($i = 0; $i -lt 10; $i++) {
        Start-Sleep -Seconds 2
        $st = aws ssm get-command-invocation --command-id $cmdId --instance-id $InstanceId --region $Region --query Status --output text 2>$null
        if ($st -in 'Success', 'Failed', 'Cancelled', 'TimedOut') { break }
    }
    $out = aws ssm get-command-invocation --command-id $cmdId --instance-id $InstanceId --region $Region --query StandardOutputContent --output text 2>$null
    if ($out) { return $out.Trim() } else { return "000" }
}

function Wait-OpenWebUIHealthy([int]$TimeoutSeconds = 180) {
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $code = Get-OpenWebUIHealth
        if ($code -eq "200") { return $true }
        Write-Host "  Open WebUI pas encore pret (HTTP $code)..." -ForegroundColor Gray
        Start-Sleep -Seconds 5
    }
    return $false
}

function Start-OpenWebUI {
    Write-Host "`n[1/4] Verification de l'etat de l'instance EC2..." -ForegroundColor Yellow
    $state = Get-EC2Status

    if ($state -ne "running") {
        Write-Host "L'instance est actuellement : '$state'. Demarrage en cours..." -ForegroundColor Cyan
        aws ec2 start-instances --instance-ids $InstanceId --region $Region | Out-Null
        
        Write-Host "Attente du passage en etat 'running'..." -ForegroundColor Yellow
        aws ec2 wait instance-running --instance-ids $InstanceId --region $Region
        Write-Host " Instance EC2 en cours d'execution !" -ForegroundColor Green
    } else {
        Write-Host " L'instance EC2 est deja 'running'." -ForegroundColor Green
    }

    Write-Host "`n[2/4] Attente de la connexion de l'agent SSM..." -ForegroundColor Yellow
    $ssmConnected = $false
    $retryCount = 0
    $maxRetries = 15

    while (-not $ssmConnected -and $retryCount -lt $maxRetries) {
        $ssmStatus = aws ssm describe-instance-information --region $Region --query "InstanceInformationList[?InstanceId=='$InstanceId'].PingStatus" --output text 2>$null
        
        if ($ssmStatus -eq "Online") {
            $ssmConnected = $true
            Write-Host " Agent SSM en ligne (Online) !" -ForegroundColor Green
        } else {
            $retryCount++
            Write-Host "  Attente de l'agent SSM... ($retryCount/$maxRetries)" -ForegroundColor Gray
            Start-Sleep -Seconds 5
        }
    }

    if (-not $ssmConnected) {
        Write-Host "[ERREUR] L'agent SSM n'a pas repondu dans les temps. Verifiez la console AWS." -ForegroundColor Red
        return
    }

    Write-Host "`n[3/4] Attente du demarrage d'Open WebUI (health check via SSM, 3 min max)..." -ForegroundColor Yellow
    if (Wait-OpenWebUIHealthy -TimeoutSeconds 180) {
        Write-Host " Open WebUI repond (HTTP 200) !" -ForegroundColor Green
    } else {
        Write-Host "[ATTENTION] Open WebUI ne repond pas encore. Le tunnel est lance quand meme : rafraichissez la page dans une minute." -ForegroundColor Red
    }

    Write-Host "`n[4/4] Ouverture du navigateur sur http://localhost:$LocalPort ..." -ForegroundColor Yellow
    Start-Process "http://localhost:$LocalPort"

    Write-Host "`n==================================================" -ForegroundColor Cyan
    Write-Host " Lancement du tunnel SSM Port Forwarding..." -ForegroundColor Green
    Write-Host " Laissez cette fenetre ouverte pendant votre session de demo." -ForegroundColor Yellow
    Write-Host " Pour fermer le tunnel, appuyez sur [Ctrl + C]." -ForegroundColor Gray
    Write-Host "==================================================" -ForegroundColor Cyan

    aws ssm start-session --target $InstanceId --region $Region --document-name AWS-StartPortForwardingSession --parameters "{\`"portNumber\`":[\`"$RemotePort\`"],\`"localPortNumber\`":[\`"$LocalPort\`"]}"
}

function Stop-OpenWebUI {
    Write-Host "`nArrivee du signal d'arret de l'instance EC2..." -ForegroundColor Yellow
    $state = Get-EC2Status

    if ($state -eq "stopped") {
        Write-Host " L'instance est deja eteinte (stopped)." -ForegroundColor Green
    } else {
        Write-Host "Envoi de la commande d'arret a l'EC2 ($InstanceId)..." -ForegroundColor Red
        aws ec2 stop-instances --instance-ids $InstanceId --region $Region | Out-Null
        Write-Host " Demande d'arret envoyee ! L'instance va s'eteindre et executer la sauvegarde S3." -ForegroundColor Green
    }
}

function Show-Status {
    Write-Host "`nConsultation du statut AWS..." -ForegroundColor Yellow
    $state = Get-EC2Status
    $ssmStatus = aws ssm describe-instance-information --region $Region --query "InstanceInformationList[?InstanceId=='$InstanceId'].PingStatus" --output text 2>$null

    Write-Host "----------------------------------------"
    Write-Host " Statut EC2  : $state" -ForegroundColor Cyan
    Write-Host " Statut SSM  : $(if ($ssmStatus) { $ssmStatus } else { 'Offline' })" -ForegroundColor Cyan
    if ($ssmStatus -eq "Online") { Write-Host " Open WebUI  : HTTP $(Get-OpenWebUIHealth)" -ForegroundColor Cyan }
    Write-Host "----------------------------------------"
}

# Boucle principale
do {
    Show-Menu
    $choice = Read-Host "`nFaites votre choix (1-5)"
    switch ($choice) {
        '1' { Start-OpenWebUI }
        '2' { 
            Start-Process "http://localhost:$LocalPort"
            aws ssm start-session --target $InstanceId --region $Region --document-name AWS-StartPortForwardingSession --parameters "{\`"portNumber\`":[\`"$RemotePort\`"],\`"localPortNumber\`":[\`"$LocalPort\`"]}" 
        }
        '3' { Stop-OpenWebUI; Pause }
        '4' { Show-Status; Pause }
        '5' { Write-Host "`nAu revoir !" -ForegroundColor Yellow; break }
        default { Write-Host "Choix invalide." -ForegroundColor Red; Start-Sleep -Seconds 1 }
    }
} while ($choice -ne '5')