#!/bin/bash
# Outils de sauvegarde de la base. À lancer sur la VM principale :
#   bash k8s/sauvegarde.sh maintenant              faire une sauvegarde tout de suite
#   bash k8s/sauvegarde.sh liste                   lister les sauvegardes disponibles
#   bash k8s/sauvegarde.sh telecharger <fichier>   copier une sauvegarde dans ~/sauvegardes de la VM
#   bash k8s/sauvegarde.sh restaurer <date>        remettre la base dans l'état de cette sauvegarde
#                                                  (<date> = la partie après "shoploc-db_", ex. 2026-11-29_0300)
set -euo pipefail
NS=shoploc
POD=sauvegarde-outil

# Petit pod temporaire qui a accès aux sauvegardes (et à la base)
outil() {
  if ! kubectl -n $NS get pod $POD >/dev/null 2>&1; then
    kubectl -n $NS apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $POD
spec:
  restartPolicy: Never
  enableServiceLinks: false
  containers:
    - name: outil
      image: postgres:16
      command: ["sleep", "3600"]
      env:
        - name: PGHOST
          value: shoploc-db
        - name: PGUSER
          valueFrom: { secretKeyRef: { name: shoploc-secrets, key: DB_USER } }
        - name: PGPASSWORD
          valueFrom: { secretKeyRef: { name: shoploc-secrets, key: DB_PASSWORD } }
      volumeMounts:
        - name: backups
          mountPath: /backups
  volumes:
    - name: backups
      persistentVolumeClaim:
        claimName: shoploc-backups
YAML
  fi
  kubectl -n $NS wait --for=condition=Ready pod/$POD --timeout=180s >/dev/null
  trap 'kubectl -n $NS delete pod $POD --wait=false >/dev/null 2>&1 || true' EXIT
}

case "${1:-}" in
  maintenant)
    JOB=sauvegarde-manuelle-$(date +%s)
    kubectl -n $NS create job $JOB --from=cronjob/shoploc-db-backup >/dev/null
    echo "Sauvegarde en cours..."
    kubectl -n $NS wait --for=condition=complete job/$JOB --timeout=300s >/dev/null
    kubectl -n $NS logs job/$JOB
    kubectl -n $NS delete job $JOB >/dev/null
    ;;
  liste)
    outil
    kubectl -n $NS exec $POD -- ls -lh /backups
    ;;
  telecharger)
    FICHIER="${2:?Indique le fichier, ex. shoploc-db_2026-11-29_0300.dump (voir: liste)}"
    outil
    mkdir -p ~/sauvegardes
    kubectl -n $NS cp "$POD:/backups/$FICHIER" ~/sauvegardes/"$FICHIER" >/dev/null
    echo "Copié dans ~/sauvegardes/$FICHIER sur la VM."
    echo "Pour le récupérer sur ton ordinateur :"
    echo "  scp -i ~/.ssh/shoploc_rsa ubuntu@<IP_VM_PRINCIPALE>:sauvegardes/$FICHIER ."
    ;;
  restaurer)
    DATE="${2:?Indique la date, ex. 2026-11-29_0300 (voir: liste)}"
    echo "La base va être remise dans l'état du $DATE. Tout ce qui a été fait depuis sera perdu."
    read -r -p "Taper OUI pour continuer : " REP
    [ "$REP" = "OUI" ] || { echo "Annulé."; exit 1; }
    outil
    kubectl -n $NS exec $POD -- test -f /backups/shoploc-db_$DATE.dump
    kubectl -n $NS exec $POD -- test -f /backups/keycloak_$DATE.dump
    echo "Arrêt des services qui utilisent la base..."
    kubectl -n $NS scale deployment catalog-service order-service identity-service api-gateway keycloak --replicas=0
    kubectl -n $NS wait --for=delete pod -l 'app in (catalog-service,order-service,identity-service,api-gateway,keycloak)' --timeout=120s || true
    echo "Restauration..."
    kubectl -n $NS exec $POD -- pg_restore --clean --if-exists --no-owner -d shoploc-db /backups/shoploc-db_$DATE.dump
    kubectl -n $NS exec $POD -- pg_restore --clean --if-exists --no-owner -d keycloak /backups/keycloak_$DATE.dump
    echo "Redémarrage des services..."
    kubectl -n $NS scale deployment keycloak --replicas=1
    kubectl -n $NS scale deployment catalog-service order-service identity-service api-gateway --replicas=2
    echo "Restauration terminée. Suivre le redémarrage : kubectl -n $NS get pods -w"
    ;;
  *)
    sed -n '2,8p' "$0"
    exit 1
    ;;
esac
