#!/usr/bin/env bash
# Despliega msvc-ingrediente y su stack de observabilidad en AWS EKS.
#
# Lo usa el job deploy-eks del pipeline, y tambien se puede ejecutar a mano
# con kubectl apuntando al cluster (aws eks update-kubeconfig ...).
#
# Variables:
#   IMAGE                   Imagen a desplegar (obligatoria), ej. ghcr.io/org/repo:sha-<commit>
#   COMMIT_SHA              Commit desplegado (por defecto: git rev-parse HEAD)
#   GRAFANA_ADMIN_PASSWORD  Clave de admin de Grafana (obligatoria la primera vez)
#   COVERAGE                Cobertura JaCoCo a publicar como metrica (opcional)
#   BRANCH                  Rama que origina el despliegue (por defecto: main)
#   RUN_ID                  ID de ejecucion de GitHub Actions (opcional)
#   ROLLOUT_TIMEOUT         Tiempo maximo del rollout (por defecto: 300s)
#   GHCR_PULL_USER / GHCR_PULL_TOKEN  Solo si el paquete GHCR es privado
#
# Comportamiento ante fallas: si el microservicio no queda listo o no pasa las
# pruebas de humo, se ejecuta rollback a la revision anterior, se registra
# cicd_deployment_success=0 y el script termina con error (el pipeline se detiene).

set -euo pipefail

NS=cocinapp
APP=msvc-ingrediente
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

: "${IMAGE:?Debe definir IMAGE}"
COMMIT_SHA="${COMMIT_SHA:-$(git -C "$RAIZ" rev-parse HEAD 2>/dev/null || echo desconocido)}"
COVERAGE="${COVERAGE:-NaN}"
BRANCH="${BRANCH:-main}"
RUN_ID="${RUN_ID:-0}"
BUILD_DURATION="${BUILD_DURATION:-NaN}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-300s}"

PF_PIDS=()

log() { echo "[$(date +%H:%M:%S)] $*"; }

limpiar() {
  for pid in "${PF_PIDS[@]:-}"; do
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  done
}
trap limpiar EXIT

# Abre un port-forward a un Service y espera a que responda
port_forward() {
  local svc="$1" local_port="$2" remote_port="$3"
  kubectl -n "$NS" port-forward "svc/$svc" "$local_port:$remote_port" >/dev/null 2>&1 &
  PF_PIDS+=("$!")
  for _ in $(seq 1 20); do
    if (echo > "/dev/tcp/127.0.0.1/$local_port") 2>/dev/null; then
      return 0
    fi
    sleep 1
  done
  log "ERROR: no se pudo abrir port-forward a $svc"
  return 1
}

# Publica las metricas del despliegue en el Pushgateway del cluster
publicar_metricas() {
  local exito="$1" duracion="$2"
  port_forward pushgateway 19091 9091 || return 0
  cat <<EOF | curl -fsS --request PUT --header "Content-Type: text/plain" \
      --data-binary @- "http://127.0.0.1:19091/metrics/job/cicd/branch/$BRANCH/entorno/eks" || true
# HELP cicd_test_coverage_percent Cobertura de lineas JaCoCo
# TYPE cicd_test_coverage_percent gauge
cicd_test_coverage_percent $COVERAGE
cicd_build_duration_seconds $BUILD_DURATION
# HELP cicd_deployment_duration_seconds Duracion del despliegue hasta disponibilidad de la API
# TYPE cicd_deployment_duration_seconds gauge
cicd_deployment_duration_seconds $duracion
# HELP cicd_deployment_success Despliegue y validaciones exitosas
# TYPE cicd_deployment_success gauge
cicd_deployment_success $exito
# HELP cicd_pipeline_run_id Identificador de ejecucion
# TYPE cicd_pipeline_run_id gauge
cicd_pipeline_run_id $RUN_ID
# HELP cicd_deployment_timestamp_seconds Momento del ultimo despliegue
# TYPE cicd_deployment_timestamp_seconds gauge
cicd_deployment_timestamp_seconds $(date +%s)
EOF
  log "Metricas CI/CD publicadas (exito=$exito, duracion=${duracion}s)"
}

diagnostico() {
  log "---- Diagnostico ----"
  kubectl -n "$NS" get pods -o wide || true
  kubectl -n "$NS" describe deployment "$APP" | tail -n 25 || true
  kubectl -n "$NS" get events --sort-by=.lastTimestamp | tail -n 20 || true
  kubectl -n "$NS" logs "deployment/$APP" --tail=50 || true
}

# Rollback a la revision anterior y detiene el pipeline
fallar_con_rollback() {
  local motivo="$1"
  log "ERROR: $motivo"
  diagnostico
  if [ -n "$IMAGEN_ANTERIOR" ]; then
    log "Ejecutando rollback a: $IMAGEN_ANTERIOR"
    kubectl -n "$NS" rollout undo "deployment/$APP" --to-revision=0 || \
      kubectl -n "$NS" set image "deployment/$APP" "$APP=$IMAGEN_ANTERIOR"
    kubectl -n "$NS" rollout status "deployment/$APP" --timeout=300s
    log "Rollback completado; la version anterior sigue en servicio"
  else
    log "No existe una version anterior sana para rollback"
  fi
  publicar_metricas 0 "$(( $(date +%s) - INICIO ))"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "## Despliegue EKS fallido"
      echo ""
      echo "- Motivo: $motivo"
      echo "- Imagen rechazada: \`$IMAGE\`"
      echo "- Version en servicio tras rollback: \`${IMAGEN_ANTERIOR:-ninguna}\`"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
  exit 1
}

log "Cluster: $(kubectl config current-context)"
log "Imagen: $IMAGE"

# 1. Namespace y secretos
kubectl apply -f "$RAIZ/k8s/namespace.yaml"

if [ -n "${GRAFANA_ADMIN_PASSWORD:-}" ]; then
  kubectl -n "$NS" create secret generic grafana-admin \
    --from-literal=password="$GRAFANA_ADMIN_PASSWORD" \
    --dry-run=client -o yaml | kubectl apply -f -
elif ! kubectl -n "$NS" get secret grafana-admin >/dev/null 2>&1; then
  log "ERROR: falta GRAFANA_ADMIN_PASSWORD para crear el secreto grafana-admin"
  exit 1
fi

if [ -n "${GHCR_PULL_TOKEN:-}" ]; then
  kubectl -n "$NS" create secret docker-registry ghcr-pull \
    --docker-server=ghcr.io \
    --docker-username="${GHCR_PULL_USER:?Debe definir GHCR_PULL_USER}" \
    --docker-password="$GHCR_PULL_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

# 1b. metrics-server: el HPA lo necesita para leer CPU y memoria de los pods
if ! kubectl -n kube-system get deployment metrics-server >/dev/null 2>&1; then
  log "Instalando metrics-server"
  kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.7.2/components.yaml
fi
kubectl -n kube-system rollout status deployment/metrics-server --timeout=180s

# 2. Configuracion de observabilidad reutilizada desde monitoring/
kubectl -n "$NS" create configmap loki-config \
  --from-file=loki.yml="$RAIZ/monitoring/loki/loki.yml" \
  --dry-run=client -o yaml | kubectl apply --server-side --force-conflicts -f -
kubectl -n "$NS" create configmap grafana-datasources \
  --from-file="$RAIZ/monitoring/grafana/provisioning/datasources/" \
  --dry-run=client -o yaml | kubectl apply --server-side --force-conflicts -f -
kubectl -n "$NS" create configmap grafana-dashboards \
  --from-file="$RAIZ/monitoring/grafana/provisioning/dashboards/" \
  --dry-run=client -o yaml | kubectl apply --server-side --force-conflicts -f -

CONFIG_HASH="$(cat "$RAIZ"/k8s/observabilidad/*.yaml "$RAIZ"/monitoring/loki/loki.yml \
  "$RAIZ"/monitoring/grafana/provisioning/*/* | sha256sum | cut -c1-16)"

# 3. Version actual, para rollback: solo cuenta si estaba disponible y es distinta
IMAGEN_ACTUAL="$(kubectl -n "$NS" get deployment "$APP" \
  -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || true)"
DISPONIBLE="$(kubectl -n "$NS" get deployment "$APP" \
  -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null || true)"
IMAGEN_ANTERIOR=""
if [ -n "$IMAGEN_ACTUAL" ] && [ "$DISPONIBLE" = "True" ] && [ "$IMAGEN_ACTUAL" != "$IMAGE" ]; then
  IMAGEN_ANTERIOR="$IMAGEN_ACTUAL"
fi
log "Version en servicio: ${IMAGEN_ACTUAL:-ninguna} (disponible: ${DISPONIBLE:-no})"

# 4. Aplicar manifiestos
INICIO=$(date +%s)
kubectl kustomize "$RAIZ/k8s" \
  | sed -e "s#__IMAGEN__#$IMAGE#g" \
        -e "s#__COMMIT__#$COMMIT_SHA#g" \
        -e "s#__CONFIG_HASH__#$CONFIG_HASH#g" \
  | kubectl apply --server-side --force-conflicts -f -

kubectl -n "$NS" annotate deployment "$APP" --overwrite \
  kubernetes.io/change-cause="commit $COMMIT_SHA (run $RUN_ID)" >/dev/null

# Misma imagen sobre un despliegue no disponible (ej. re-run tras una falla):
# se fuerza un rollout nuevo para no heredar el plazo vencido del intento anterior
if [ "$IMAGEN_ACTUAL" = "$IMAGE" ] && [ "$DISPONIBLE" != "True" ]; then
  log "Reintento sobre la misma imagen: reiniciando rollout"
  kubectl -n "$NS" rollout restart "deployment/$APP"
fi

# 5. Esperar el rollout del microservicio
log "Esperando rollout de $APP (timeout $ROLLOUT_TIMEOUT)"
if ! kubectl -n "$NS" rollout status "deployment/$APP" --timeout="$ROLLOUT_TIMEOUT"; then
  fallar_con_rollback "El microservicio no quedo listo dentro de $ROLLOUT_TIMEOUT"
fi

# 6. Prueba de humo de la API
port_forward "$APP" 18080 80
API_OK=0
for i in $(seq 1 20); do
  if curl -fsS http://127.0.0.1:18080/actuator/health | grep -q '"UP"' \
     && curl -fsS -o /dev/null http://127.0.0.1:18080/api/ingredientes; then
    API_OK=1
    break
  fi
  log "Esperando API... ($i/20)"
  sleep 3
done
[ "$API_OK" = 1 ] || fallar_con_rollback "La API no respondio la prueba de humo"
DURACION=$(( $(date +%s) - INICIO ))
log "API disponible en ${DURACION}s"

# 7. Stack de observabilidad
for dep in pushgateway prometheus loki alloy grafana; do
  kubectl -n "$NS" rollout status "deployment/$dep" --timeout=300s
done

# 8. Prometheus recolecta metricas de todos los pods del microservicio
port_forward prometheus 19090 9090
PROM_OK=0
for i in $(seq 1 30); do
  if curl -fsSG http://127.0.0.1:19090/api/v1/query \
       --data-urlencode "query=up{job=\"$APP\"}" \
     | jq -e '.data.result | length > 0 and all(.value[1] == "1")' >/dev/null; then
    PROM_OK=1
    break
  fi
  log "Esperando metricas en Prometheus... ($i/30)"
  sleep 5
done
[ "$PROM_OK" = 1 ] || { log "ERROR: Prometheus no recolecta metricas de $APP"; exit 1; }
log "Prometheus OK"

# 9. Loki recibe logs del microservicio
port_forward loki 13100 3100
LOKI_OK=0
for i in $(seq 1 30); do
  curl -fsS -o /dev/null http://127.0.0.1:18080/api/ingredientes || true
  if curl -fsSG http://127.0.0.1:13100/loki/api/v1/query_range \
       --data-urlencode "query={job=\"$APP\",namespace=\"$NS\"}" \
       --data-urlencode 'limit=5' \
     | jq -e '.data.result | any(.values | length > 0)' >/dev/null; then
    LOKI_OK=1
    break
  fi
  log "Esperando logs en Loki... ($i/30)"
  sleep 5
done
[ "$LOKI_OK" = 1 ] || { log "ERROR: Loki no recibe logs de $APP"; exit 1; }
log "Loki OK"

# 10. Metricas del pipeline
publicar_metricas 1 "$DURACION"

# 11. Resumen
URL_API="$(kubectl -n "$NS" get svc "$APP" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' || true)"
URL_GRAFANA="$(kubectl -n "$NS" get svc grafana -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' || true)"

kubectl -n "$NS" get deployments,pods,svc,hpa,pdb -o wide

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "## Despliegue en AWS EKS"
    echo ""
    echo "| Indicador | Resultado |"
    echo "| --- | --- |"
    echo "| Imagen | \`$IMAGE\` |"
    echo "| Version anterior | \`${IMAGEN_ANTERIOR:-ninguna}\` |"
    echo "| Tiempo hasta API disponible | ${DURACION} s |"
    echo "| Cobertura JaCoCo | $COVERAGE % |"
    echo "| Prometheus / Loki | OK / OK |"
    echo "| API | http://${URL_API:-pendiente}/api/ingredientes |"
    echo "| Grafana | http://${URL_GRAFANA:-pendiente} |"
  } >> "$GITHUB_STEP_SUMMARY"
fi

log "Despliegue EKS completado"
log "API:     http://${URL_API:-<pendiente>}/api/ingredientes"
log "Grafana: http://${URL_GRAFANA:-<pendiente>}"
