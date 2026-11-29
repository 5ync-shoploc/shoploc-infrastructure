# shoploc-infrastructure

Déploiement de ShopLoc sur le cloud OpenStack de l'Université de Lille, de deux façons :

- **Kubernetes (k3s) sur 3 VM** — dossier `k8s/` : chaque service en 2 copies réparties sur les VM, reprise automatique si une VM tombe, montée en charge automatique. C'est le déploiement principal.
- **Docker Compose sur 1 VM** — `docker-compose.yml` : solution simple, gardée en secours.

## Contenu

```text
shoploc-infrastructure/
├── docker-compose.yml        les 10 conteneurs : 2 PostgreSQL, Keycloak, config-server,
│                             catalog, order, identity, api-gateway, frontend
├── .env.example              modèle des mots de passe (valeurs factices)
├── .env                      les vrais mots de passe : UNIQUEMENT sur la VM, jamais commité
└── keycloak/
    └── realm-shoploc.json    realm importé au premier démarrage (copie de shoploc-identity-service)
```

Les images sont publiées sur GHCR (`ghcr.io/5ync-shoploc/<dépôt>:develop`) par le workflow CD de chaque dépôt.

## Principes

- Seul le front est public (port 80). La console Keycloak est sur le port 8180.
  PostgreSQL, la Gateway et les services ne sont joignables qu'à l'intérieur du réseau Docker.
- Dans un conteneur, `localhost` désigne le conteneur lui-même : les services se joignent
  par leur nom (`http://catalog-service:8081`, `http://keycloak:8080`…), donné par des variables
  d'environnement (`DB_URL`, `CATALOG_URL`, `ORDER_URL`, `IDENTITY_URL`, `KEYCLOAK_URL`…).
- Chaque service garde le port défini dans le config-server (8081, 8082, 8083, Gateway 8080).

## Premier lancement (sur la VM)

```bash
cd /opt/shoploc/shoploc-infrastructure
cp .env.example .env && nano .env      # remplacer toutes les valeurs
docker compose pull
docker compose up -d
docker compose ps
```

## Commandes utiles

| Besoin | Commande |
| --- | --- |
| État des services | `docker compose ps` |
| Logs d'un service | `docker compose logs -f order-service` |
| Mettre à jour un service | `docker compose pull order-service && docker compose up -d order-service` |
| Revenir à une version | `TAG=<sha du commit>` dans `.env`, puis `docker compose up -d` |
| Tout arrêter (données gardées) | `docker compose down` |
| Tout effacer, bases comprises | `docker compose down -v` |

## Kubernetes (k3s)

```text
k8s/
├── 10-postgres.yaml              PostgreSQL (base shoploc-db + base keycloak), épinglé sur la VM 1
├── 20-keycloak.yaml              Keycloak, épinglé sur la VM 1 ; console sur le port 30180
├── 30-config-server.yaml         1 copie
├── 40-services.yaml              catalog, order, identity, api-gateway : 2 copies chacun
├── 50-frontend.yaml              front en 2 copies + Ingress (port 80 de chaque VM)
├── 60-haute-disponibilite.yaml   montée en charge auto (HPA) + PodDisruptionBudgets
└── deploy.sh                     crée les secrets depuis .env puis applique tout
```

| Besoin | Commande (sur la VM 1) |
| --- | --- |
| Déployer / mettre à jour | `bash k8s/deploy.sh` |
| État des copies et VM | `kubectl -n shoploc get pods -o wide` |
| Logs d'un service | `kubectl -n shoploc logs deploy/order-service` |
| Changer le nombre de copies | `kubectl -n shoploc scale deploy/catalog-service --replicas=3` |
| État de la montée en charge | `kubectl -n shoploc get hpa` |
| Redémarrer un service | `kubectl -n shoploc rollout restart deploy/order-service` |

Une VM qui ne répond plus voit ses copies recréées sur les autres après 30 secondes.
PostgreSQL et Keycloak restent sur la VM 1 (données sur son disque) : c'est la limite connue de cette architecture.

## Sauvegarde de la base

Chaque nuit à 3 h, Kubernetes sauvegarde la base ShopLoc et celle de Keycloak
(`k8s/70-sauvegarde.yaml`). Les 7 derniers jours sont conservés sur une des petites VM.

Sur la VM principale, depuis `/opt/shoploc/shoploc-infrastructure` :

| Commande | Effet |
|---|---|
| `bash k8s/sauvegarde.sh maintenant` | Sauvegarde immédiate |
| `bash k8s/sauvegarde.sh liste` | Liste des sauvegardes |
| `bash k8s/sauvegarde.sh telecharger <fichier>` | Copie une sauvegarde dans `~/sauvegardes` de la VM (puis `scp` vers son ordinateur) |
| `bash k8s/sauvegarde.sh restaurer <date>` | Remet la base dans l'état d'une sauvegarde (demande confirmation) |
