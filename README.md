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
 
---

## 1. `docker-compose.yml`

```yaml
name: shoploc
 
services:
 
  # ---------- Shared application database (used by all business services) ----------
  shoploc-db:
    image: postgres:16
    container_name: shoploc-db
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${DB_NAME:-shoploc}
      POSTGRES_USER: ${DB_USER:-shoploc}
      POSTGRES_PASSWORD: ${DB_PASSWORD:?DB_PASSWORD is missing in the .env file}
    ports:
      - "${DB_HOST_PORT:-5432}:5432"
    volumes:
      - shoploc-db-data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${DB_USER:-shoploc} -d ${DB_NAME:-shoploc}"]
      interval: 5s
      timeout: 3s
      retries: 10
    networks:
      - shoploc-network
 
  # ---------- Dedicated Keycloak database (isolated from the application data) ----------
  keycloak-db:
    image: postgres:16
    container_name: shoploc-keycloak-db
    restart: unless-stopped
    environment:
      POSTGRES_DB: ${KEYCLOAK_DB_NAME:-keycloak}
      POSTGRES_USER: ${KEYCLOAK_DB_USER:-keycloak}
      POSTGRES_PASSWORD: ${KEYCLOAK_DB_PASSWORD:?KEYCLOAK_DB_PASSWORD is missing in the .env file}
    # No published port: only Keycloak reaches this database, through the Docker network
    volumes:
      - keycloak-db-data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${KEYCLOAK_DB_USER:-keycloak} -d ${KEYCLOAK_DB_NAME:-keycloak}"]
      interval: 5s
      timeout: 3s
      retries: 10
    networks:
      - shoploc-network
 
  # ---------- Authentication ----------
  keycloak:
    image: quay.io/keycloak/keycloak:26.0
    container_name: shoploc-keycloak
    restart: unless-stopped
    # start-dev is meant for development only; --import-realm loads realm-shoploc.json at startup
    command: start-dev --import-realm
    environment:
      KC_DB: postgres
      KC_DB_URL: jdbc:postgresql://keycloak-db:5432/${KEYCLOAK_DB_NAME:-keycloak}
      KC_DB_USERNAME: ${KEYCLOAK_DB_USER:-keycloak}
      KC_DB_PASSWORD: ${KEYCLOAK_DB_PASSWORD}
      KC_BOOTSTRAP_ADMIN_USERNAME: ${KEYCLOAK_ADMIN:-admin}
      KC_BOOTSTRAP_ADMIN_PASSWORD: ${KEYCLOAK_ADMIN_PASSWORD:?KEYCLOAK_ADMIN_PASSWORD is missing in the .env file}
      KC_HEALTH_ENABLED: "true"
    ports:
      - "${KEYCLOAK_HOST_PORT:-8180}:8080"
    volumes:
      # The realm is imported only if it does not exist yet; an existing realm is left untouched
      - ./keycloak/realm-shoploc.json:/opt/keycloak/data/import/realm-shoploc.json:ro
    depends_on:
      keycloak-db:
        condition: service_healthy
    healthcheck:
      # Keycloak has no curl: query the management port (9000) with plain bash
      test: ["CMD-SHELL", "exec 3<>/dev/tcp/127.0.0.1/9000 && echo -e 'GET /health/ready HTTP/1.1\\r\\nHost: localhost\\r\\nConnection: close\\r\\n\\r\\n' >&3 && grep -q '\"status\": \"UP\"' <&3"]
      interval: 10s
      timeout: 5s
      retries: 15
      start_period: 40s
    networks:
      - shoploc-network
 
  # ---------- Centralized configuration ----------
  config-server:
    image: ${DOCKERHUB_USER}/shoploc-config-server:${CONFIG_TAG:-develop}
    container_name: shoploc-config-server
    restart: unless-stopped
    environment:
      SERVER_PORT: 8888
      # If the Config Server reads a Git repository of configuration files:
      # SPRING_CLOUD_CONFIG_SERVER_GIT_URI: ${CONFIG_REPO_URI}
    ports:
      - "8888:8888"
    networks:
      - shoploc-network
 
  # ---------- Business microservices (all use the shared database) ----------
  catalog-service:
    image: ${DOCKERHUB_USER}/shoploc-catalog-service:${CATALOG_TAG:-develop}
    container_name: shoploc-catalog-service
    restart: unless-stopped
    environment:
      SERVER_PORT: 8080
      SPRING_DATASOURCE_URL: jdbc:postgresql://shoploc-db:5432/${DB_NAME:-shoploc}
      SPRING_DATASOURCE_USERNAME: ${DB_USER:-shoploc}
      SPRING_DATASOURCE_PASSWORD: ${DB_PASSWORD}
      # Only if the service embeds the Spring Cloud Config client:
      # SPRING_CONFIG_IMPORT: optional:configserver:http://config-server:8888
    ports:
      - "${CATALOG_HOST_PORT:-8081}:8080"
    depends_on:
      shoploc-db:
        condition: service_healthy
      config-server:
        condition: service_started
    networks:
      - shoploc-network
 
  order-service:
    image: ${DOCKERHUB_USER}/shoploc-order-service:${ORDER_TAG:-develop}
    container_name: shoploc-order-service
    restart: unless-stopped
    environment:
      SERVER_PORT: 8080
      SPRING_DATASOURCE_URL: jdbc:postgresql://shoploc-db:5432/${DB_NAME:-shoploc}
      SPRING_DATASOURCE_USERNAME: ${DB_USER:-shoploc}
      SPRING_DATASOURCE_PASSWORD: ${DB_PASSWORD}
      # SPRING_CONFIG_IMPORT: optional:configserver:http://config-server:8888
    ports:
      - "${ORDER_HOST_PORT:-8082}:8080"
    depends_on:
      shoploc-db:
        condition: service_healthy
      config-server:
        condition: service_started
    networks:
      - shoploc-network
 
  # ---------- Single entry point ----------
  api-gateway:
    image: ${DOCKERHUB_USER}/shoploc-api-gateway:${GATEWAY_TAG:-develop}
    container_name: shoploc-api-gateway
    restart: unless-stopped
    environment:
      SERVER_PORT: 8080
      # Internal service URLs, to be used in the gateway routes (see section 4)
      CATALOG_SERVICE_URL: http://catalog-service:8080
      ORDER_SERVICE_URL: http://order-service:8080
      # Enable once Keycloak security is wired in (see section 4):
      # SPRING_SECURITY_OAUTH2_RESOURCESERVER_JWT_ISSUER_URI: http://localhost:${KEYCLOAK_HOST_PORT:-8180}/realms/shoploc
      # SPRING_SECURITY_OAUTH2_RESOURCESERVER_JWT_JWK_SET_URI: http://keycloak:8080/realms/shoploc/protocol/openid-connect/certs
      # SPRING_CONFIG_IMPORT: optional:configserver:http://config-server:8888
    ports:
      - "8080:8080"
    depends_on:
      config-server:
        condition: service_started
      catalog-service:
        condition: service_started
      order-service:
        condition: service_started
      keycloak:
        condition: service_started
    networks:
      - shoploc-network
 
volumes:
  shoploc-db-data:
  keycloak-db-data:
 
networks:
  shoploc-network:
    driver: bridge
```

## 2. Import automatique du realm Keycloak

Place ton fichier dans `shoploc-infrastructure/keycloak/realm-shoploc.json`. Au démarrage, Keycloak (`--import-realm`) crée le realm décrit dans ce fichier : clients, rôles, utilisateurs de test.

- L'import ne se fait que si le realm **n'existe pas encore** dans la base de Keycloak. Un realm déjà présent n'est jamais écrasé : si tu modifies le JSON, il faut repartir d'une base Keycloak vide :
```powershell
docker compose rm -sf keycloak keycloak-db
docker volume rm shoploc_keycloak-db-data
docker compose up -d
```

- Vérifie que le champ `"realm"` du JSON vaut bien `shoploc` (c'est le nom utilisé dans les URLs `/realms/shoploc` du compose).
- Le fichier est versionné dans Git : n'y mets que des mots de passe et secrets de **développement**.
## 3. `.env.example` (puis `cp .env.example .env`)

```text
# Docker Hub namespace used to pull the service images
DOCKERHUB_USER=your-dockerhub-username
 
# Shared application database (catalog, order, ...)
DB_NAME=shoploc
DB_USER=shoploc
DB_PASSWORD=change-me
DB_HOST_PORT=5432
 
# Dedicated Keycloak database (separate container and volume)
KEYCLOAK_DB_NAME=keycloak
KEYCLOAK_DB_USER=keycloak
KEYCLOAK_DB_PASSWORD=change-me-too
 
# Keycloak admin console
KEYCLOAK_ADMIN=admin
KEYCLOAK_ADMIN_PASSWORD=change-me-as-well
KEYCLOAK_HOST_PORT=8180
 
# Image tags (use "local" to run an image built on your machine)
CONFIG_TAG=develop
CATALOG_TAG=develop
ORDER_TAG=develop
GATEWAY_TAG=develop
```

> Ajoute `.env` au `.gitignore` de `shoploc-infrastructure`. Pour utiliser une image construite en local, mets par exemple `CATALOG_TAG=local`.

### Ports sur ton poste

| Service | URL |
| --- | --- |
| API Gateway (entrée unique) | http://localhost:8080 |
| catalog-service | http://localhost:8081 |
| order-service | http://localhost:8082 |
| Config Server | http://localhost:8888 |
| Keycloak (console admin) | http://localhost:8180 |
| PostgreSQL (base commune) | localhost:5432 |
| PostgreSQL de Keycloak | non exposée (réseau Docker uniquement) |

Si un PostgreSQL local tourne déjà sur 5432, mets `DB_HOST_PORT=5433` dans `.env`.
 
---

## 4. Ce qu'il faut adapter dans le code des services (une seule fois)

### API Gateway : URLs des routes

Dans le `application.yaml` du gateway, remplace les URLs en dur par des variables avec valeur par défaut. Le même fichier marche en local (valeur par défaut) et dans Docker (variable de `docker compose`) :

```yaml
# Exemple : à adapter à la structure exacte de tes routes
uri: ${CATALOG_SERVICE_URL:http://localhost:8081}
uri: ${ORDER_SERVICE_URL:http://localhost:8082}
```

### Base de données commune

Les deux services pointent vers la même base (`shoploc`) : leurs tables cohabitent dans le même schéma. Évite les collisions de noms de tables (par exemple en préfixant avec `@Table(name = "catalog_products")` ou en utilisant un schéma par service). Pense à justifier ce choix, et son compromis (couplage entre services, évolutions de schéma à coordonner), dans la partie 1.3 du rendu.

### Sécurité Keycloak (quand elle est branchée)

Un jeton obtenu via `localhost:8180` porte l'émetteur `http://localhost:8180/realms/shoploc`. Le gateway doit valider cet émetteur (`ISSUER_URI` avec `localhost`) mais récupérer les clés par le réseau Docker (`JWK_SET_URI` avec `keycloak:8080`). C'est ce que prévoient les deux lignes commentées du compose ; sinon tu obtiens des erreurs 401.

### Config Server

Active `SPRING_CONFIG_IMPORT` dans un service **seulement** s'il a la dépendance cliente Spring Cloud Config, sinon il ne démarrera pas. Si aucun service ne l'utilise encore, retire les `depends_on: config-server` pour alléger le démarrage.
 
---

## 5. Dockerfile de chaque service

Principe commun : le jar est construit **avant** (`mvn -B clean package -DskipTests`, en local ou dans la CI) car le POM parent est sur GitHub Packages ; le Dockerfile ne fait que l'embarquer. `JAVA_OPTS` limite la mémoire de la JVM à 75 % de celle du conteneur, utile quand toute la stack tourne sur un seul poste.

### `shoploc-catalog-service/Dockerfile`

```dockerfile
FROM eclipse-temurin:21-jre
 
RUN useradd -r -u 1001 appuser
WORKDIR /app
 
COPY target/*.jar app.jar
 
USER appuser
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75"
EXPOSE 8080
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
```

### `shoploc-order-service/Dockerfile`

```dockerfile
FROM eclipse-temurin:21-jre
 
RUN useradd -r -u 1001 appuser
WORKDIR /app
 
COPY target/*.jar app.jar
 
USER appuser
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75"
EXPOSE 8080
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
```

### `shoploc-api-gateway/Dockerfile`

```dockerfile
FROM eclipse-temurin:21-jre
 
RUN useradd -r -u 1001 appuser
WORKDIR /app
 
COPY target/*.jar app.jar
 
USER appuser
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75"
EXPOSE 8080
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
```

### `shoploc-config-server/Dockerfile`

```dockerfile
FROM eclipse-temurin:21-jre
 
RUN useradd -r -u 1001 appuser
WORKDIR /app
 
COPY target/*.jar app.jar
 
USER appuser
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75"
EXPOSE 8888
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
```

### `.dockerignore` (identique dans chaque service)

```text
.git
.github
.idea
*.md
.env
```

> Ne mets pas `target/` dans le `.dockerignore`. Les futurs services (`identity`, `loyalty`, `governance`) reprennent exactement le même Dockerfile.

### Publier chaque image sur Docker Hub

Chaque service doit avoir son `.github/workflows/cd.yml`. Reprends celui du `catalog-service` et change uniquement la ligne :

```yaml
images: ${{ secrets.DOCKERHUB_USERNAME }}/shoploc-order-service   # puis -api-gateway, -config-server
```
 
---

## 6. Utilisation

```powershell
cd shoploc-infrastructure
copy .env.example .env          # puis renseigner les mots de passe
docker compose up -d --pull always   # télécharge les dernières images et démarre tout
docker compose ps
docker compose logs -f api-gateway
```

| Besoin | Commande |
| --- | --- |
| Démarrer un seul service (et ses dépendances) | `docker compose up -d catalog-service` |
| Désactiver un service | le commenter dans `docker-compose.yml` (et ses `depends_on`) |
| Récupérer les changements des autres | `docker compose pull` puis `docker compose up -d` |
| Tester ta propre image locale | `CATALOG_TAG=local` dans `.env`, après `docker build -t <user>/shoploc-catalog-service:local .` |
| Tout arrêter, données conservées | `docker compose down` |
| Tout arrêter **et supprimer les deux bases** (données et Keycloak) | `docker compose down -v` |

Si tu modifies `realm-shoploc.json` après un premier démarrage, il faut repartir d'une base Keycloak vide (voir section 2).
 