# shoploc-infrastructure

Déploiement complet de ShopLoc avec Docker Compose, sur la VM OpenStack de l'Université de Lille.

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
