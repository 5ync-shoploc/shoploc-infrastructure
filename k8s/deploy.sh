#!/bin/bash
# Déploie (ou met à jour) ShopLoc sur le cluster k3s. À lancer sur la VM 1 :
#   cd /opt/shoploc/shoploc-infrastructure && bash k8s/deploy.sh
# Prérequis : le fichier .env (mots de passe + GHCR_USER/GHCR_TOKEN), jamais commité.
set -euo pipefail
cd "$(dirname "$0")/.."
NS=shoploc
[ -f .env ] || { echo ".env manquant : cp .env.example .env et remplir les valeurs"; exit 1; }
set -a; . ./.env; set +a

kubectl create namespace $NS --dry-run=client -o yaml | kubectl apply -f -

# Mots de passe (lus depuis .env)
kubectl -n $NS create secret generic shoploc-secrets \
  --from-literal=DB_USER="$DB_USER" \
  --from-literal=DB_PASSWORD="$DB_PASSWORD" \
  --from-literal=KEYCLOAK_ADMIN_PASSWORD="$KEYCLOAK_ADMIN_PASSWORD" \
  --from-literal=IDENTITY_CLIENT_SECRET="$IDENTITY_CLIENT_SECRET" \
  --dry-run=client -o yaml | kubectl apply -f -

# Accès aux images privées de GHCR
kubectl -n $NS create secret docker-registry ghcr \
  --docker-server=ghcr.io --docker-username="$GHCR_USER" --docker-password="$GHCR_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -

# Realm Keycloak
kubectl -n $NS create configmap keycloak-realm --from-file=realm-shoploc.json=keycloak/realm-shoploc.json \
  --dry-run=client -o yaml | kubectl apply -f -

# Toute l'application
kubectl -n $NS apply -f k8s/

# Branche suivie (develop ou main) : les images utilisent l'étiquette TAG du .env
TAG="${TAG:-develop}"
for d in config-server catalog-service order-service identity-service governance-service api-gateway frontend; do
  kubectl -n $NS set image deployment/$d $d=ghcr.io/5ync-shoploc/shoploc-$d:$TAG >/dev/null
done

kubectl -n $NS get pods -o wide
echo "Déploiement lancé. Suivre le démarrage : kubectl -n $NS get pods -w"
