# Démo – lundi 14/12/2026, 16h (8 à 10 min)

**Message clé :** *« Un assistant IA privé, avec mes propres documents, sur AWS : aucun port ouvert, aucune clé AWS stockée, ~2 $/mois quand il dort. »*

## Déroulé

| # | Durée | Séquence | Ce que je montre | Ce que je dis |
|---|---|---|---|---|
| 1 | 1 min 30 | **Le problème et l'architecture** | Schéma de [architecture.md](architecture.md) (mermaid ou capture) | Besoin : utiliser des LLM sur mes documents sans les envoyer à un service grand public, à coût maîtrisé. Open WebUI sur une EC2 Graviton, modèles via Amazon Bedrock dans la région Stockholm, données en UE. |
| 2 | 1 min 30 | **Lancement en 1 clic** | `openwebui-manager.ps1` → option 4 (statut), puis option 2 (tunnel), le navigateur s'ouvre | L'accès passe par **Session Manager** : le PC ouvre une connexion sortante, et le SG n'autorise aucun port d'administration (pas de SSH). Le droit d'accès, c'est IAM. *(L'instance est déjà démarrée depuis H-15 : ne pas attendre le boot en direct.)* |
| 3 | 2 min | **Chat** | Nova Pro, puis **Claude Sonnet 4.6** si débloqué (sinon Nova 2 Lite) | La passerelle appelle Bedrock avec le **rôle IAM** de l'instance : identifiants temporaires via IMDSv2, aucun secret AWS dans l'application. Changer de modèle = un menu déroulant. |
| 4 | 2 min | **RAG sur ma Connaissance** | Nouveau chat → `#` → sélectionner la Connaissance → question préparée → montrer les **citations de sources** | Les documents sont découpés et vectorisés par **Titan Embeddings v2** (Bedrock), stockés dans Chroma sur l'instance. Le modèle répond en citant ses sources. |
| 5 | 1 min 30 | **Arrêt et sauvegarde** | Console S3 → `backups/latest/webui.db` → *Show versions* (versions précédentes visibles) | À l'arrêt, un service systemd synchronise les données vers S3 (chiffré, accès public bloqué, **versionné**). *(Montrer les versions existantes : ne pas arrêter l'instance pendant la démo, l'arrêter à la fin.)* |
| 6 | 1 min 30 | **Coûts et améliorations** | Tableau des coûts du [README](../README.md#coûts-réels) | ~2 $/mois arrêtée (EBS 1,67 $, S3 0,05 $), calcul gratuit (offre t4g), IP publique 0,005 $/h. Pas de NAT (~35 $/mois évités). Améliorations : IaC, sauvegarde périodique cohérente, politique IAM plus fine, ALB+Cognito pour plusieurs utilisateurs. |

### Question RAG préparée
À adapter au document chargé dans la Connaissance. Tester **dimanche soir**, et garder une capture de la bonne réponse avec ses sources :
- *« D'après mes documents, quels sont [les 3 points clés de …] ? Cite tes sources. »*
- Prévoir une question à laquelle le document **ne répond pas**, pour montrer que le modèle le signale.

## Checklist J-1 (dimanche 13/12)

- [ ] Formulaire Anthropic soumis ? Tester Claude Sonnet 4.6 et Haiku 4.5 dans Open WebUI. Sinon, le scénario se fait avec Nova Pro.
- [ ] Dans *Admin → Connexions*, Model IDs limités aux modèles qui marchent, et ancienne connexion `bedrock-mantle` désactivée.
- [ ] La Connaissance contient le(s) bon(s) document(s). La question préparée donne une bonne réponse avec citations. Capture faite.
- [ ] Mot de passe admin d'Open WebUI changé et rangé dans un gestionnaire de mots de passe (il est en clair dans un fichier texte).
- [ ] Schéma d'architecture prêt à l'écran (rendu mermaid ou capture).
- [ ] Tester le cycle complet : option 3 (arrêt), vérifier la nouvelle version dans S3, option 1 (redémarrage).
- [ ] Instance **arrêtée** pour la nuit.

## Checklist H-1 (lundi, 15h)

- [ ] **15h45** : option 1 (démarrage + tunnel). Attendre que `/health` réponde 200.
- [ ] Se connecter à Open WebUI. Envoyer **un message à chaque modèle** de la démo (préchauffe) et lancer la question RAG une fois.
- [ ] Onglets ouverts : Open WebUI (`localhost:8080`), console **EC2** (instance, onglet Security), console **S3** (bucket, *Show versions*), console **Bedrock** (Model catalog), console **Billing/Cost Explorer** (si accessible), schéma d'architecture.
- [ ] Fenêtre PowerShell du script visible (menu affiché), police agrandie.
- [ ] Notifications coupées, autres onglets fermés, écran partagé testé.
- [ ] Captures de secours ouvertes dans un dossier (plan B).

## Questions probables et réponses courtes

| Question | Réponse |
|---|---|
| Pourquoi pas SSH ? | Session Manager : pas de port à ouvrir, pas de clé à gérer, accès contrôlé par IAM et journalisable (CloudTrail). |
| L'instance a une IP publique, c'est risqué ? | Le SG n'accepte aucune connexion d'administration ; l'IP sert à sortir vers Bedrock, S3 et SSM. L'alternative (sous-réseau privé + NAT) coûte ~35 $/mois même éteinte. Pour un usage pro : endpoints VPC + sous-réseau privé. |
| Où sont les clés API ? | Aucune clé AWS : rôle IAM et identifiants temporaires via IMDSv2. La seule clé est celle de la passerelle, interne à l'instance et non exposée sur le réseau. |
| Et si l'instance tombe ? | Données dans S3 (versionné), procédure de restauration documentée (runbook). Limite assumée : RPO = dernier arrêt. Version pro : RDS/EFS ou sauvegarde périodique, et AWS Backup sur l'EBS. |
| Pourquoi Graviton (t4g) ? | ~20 % moins cher que x86 à performance égale, offre gratuite t4g, images Docker multi-architecture. |
| Combien ça coûte ? | ~2 $/mois éteinte. Allumée : calcul gratuit actuellement, IP publique 0,12 $/jour, plus les tokens Bedrock (quelques centimes par session de test). |
| Les données partent-elles chez un tiers ? | Inférence sur Bedrock dans les régions UE (profils `eu.*`). AWS n'utilise pas les prompts pour entraîner les modèles. Embeddings et index vectoriel restent dans le compte. |
| Comment passer à plusieurs utilisateurs ? | ALB + HTTPS (ACM) + authentification (Cognito/OIDC dans Open WebUI), RDS PostgreSQL, Auto Scaling, sous-réseaux privés. |
| Pourquoi une passerelle et pas l'endpoint OpenAI natif de Bedrock ? | L'endpoint natif demandait une clé API qui expirait en 12 h et ne donnait accès qu'à certains modèles. La passerelle utilise le rôle IAM et l'API Converse : tous les modèles, sans secret. |
| Lien avec la certification ? | Sécurité (IAM, SG, SSM), résilience (S3 versionné, restauration), performance/coût (Graviton, arrêt programmé, pas de NAT) : les 4 domaines du SAA-C03. |

## Plan B

| Incident | Repli |
|---|---|
| L'instance ne démarre pas ou SSM reste Offline | Montrer les captures (dossier de secours) + la console EC2. Expliquer l'architecture sur le schéma. Ne pas déboguer en direct plus de 60 s. |
| Le tunnel coupe | Option 2 du script (relance du tunnel seul, ~10 s). |
| Claude en erreur | Passer sur **Nova Pro** et le dire franchement : « accès Anthropic en attente de validation du formulaire de cas d'usage ». |
| Nova en erreur aussi | gpt-oss-20b. Sinon, vérifier la passerelle (`docker ps` via le runbook) et montrer la capture d'une réponse. |
| RAG sans citations ou réponse hors sujet | Montrer la capture de la répétition, puis expliquer le pipeline (découpage → Titan → Chroma → prompt). |
| Lenteur | Annoncer « démarrage à froid », passer à la séquence suivante (S3, coûts) et revenir au chat ensuite. |
| Après la démo | **Option 3** (arrêt + sauvegarde), vérifier la nouvelle version dans S3. |
