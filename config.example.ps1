# Copier ce fichier en config.local.ps1 (ignoré par git) et remplacer les valeurs.
$InstanceId = "<INSTANCE_ID>"     # ex. i-0123456789abcdef0
$Region     = "eu-north-1"        # région de l'instance et de Bedrock
$LocalPort  = "8080"              # port local du tunnel SSM
$RemotePort = "8080"              # port d'Open WebUI sur l'instance
