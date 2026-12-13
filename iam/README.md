# Politiques IAM

Les valeurs propres au compte sont remplacées par `<ACCOUNT_ID>`, `<REGION>`, `<INSTANCE_ID>` et `<BACKUP_BUCKET>`.

| Fichier | Rattachée à | Statut |
|---|---|---|
| `role-ec2-inline-s3-backup.json` | rôle de l'instance (inline) | **en place** : sauvegarde `aws s3 sync` vers le bucket |
| `user-inline-ec2-start-stop.json` | utilisateur IAM du PC (inline) | **en place** : statut, démarrage et arrêt limités à l'instance |
| `role-ec2-bedrock-least-privilege.json` | rôle de l'instance | **recommandée** : remplacerait `AmazonBedrockFullAccess` (invocation limitée aux modèles utilisés et aux profils `eu.*`) |
| `role-ec2-inline-s3-backup-recommended.json` | rôle de l'instance | **recommandée** : ajoute `GetObjectVersion`/`ListBucketVersions` pour restaurer une version antérieure, et limite au préfixe `backups/` |
| `user-inline-ssm-session-recommended.json` | utilisateur IAM du PC | **recommandée** : remplacerait `AmazonSSMFullAccess` (sessions et commandes sur l'instance uniquement) |

En place aussi, comme politiques gérées AWS : `AmazonSSMManagedInstanceCore` et `AmazonBedrockFullAccess` sur le rôle, `AmazonSSMFullAccess` sur l'utilisateur.

> Les politiques « recommandées » n'ont pas été appliquées ni testées sur le compte. À valider avec l'IAM Policy Simulator avant de remplacer les politiques gérées.
