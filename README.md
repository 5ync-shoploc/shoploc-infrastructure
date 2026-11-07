# Docker compose complet ShopLoc + Dockerfile de chaque service (v2)

Contenu : base PostgreSQL **commune** à tous les services, base PostgreSQL **dédiée** à Keycloak (avec import automatique de `realm-shoploc.json`), Config Server, `catalog-service`, `order-service` et `api-gateway`. Un `docker compose up -d` démarre tout, dans le bon ordre, avec un volume par base. Les commentaires du code sont en anglais.

## Arborescence du dépôt `shoploc-infrastructure`

```text
shoploc-infrastructure/
├── docker-compose.yml
├── .env                  <- NOT committed (add it to .gitignore)
├── .env.example          <- committed, dummy values
└── keycloak/
    └── realm-shoploc.json
```