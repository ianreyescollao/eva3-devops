# Despliegue en AWS EKS (AWS Academy Learner Lab)

Esta guía describe cómo se crea el clúster, cómo el pipeline despliega en él y cómo se generan las evidencias de fallas.

## 1. Arquitectura

```mermaid
flowchart LR
    subgraph GH[GitHub Actions - push a main]
        P[pruebas: JUnit, JaCoCo, SonarCloud] --> D[docker: build + Trivy + GHCR]
        D --> S[deploy: Docker Compose + pruebas de humo]
        S --> E[deploy-eks: scripts/desplegar-eks.sh]
    end

    E -->|kubectl apply| NS

    subgraph EKS[AWS EKS - cocinapp-eks]
        subgraph NS[namespace cocinapp]
            APP[msvc-ingrediente<br/>Deployment + LoadBalancer]
            PROM[Prometheus<br/>+ reglas de alerta]
            PG[Pushgateway]
            LOKI[Loki]
            AL[Alloy]
            GRAF[Grafana<br/>LoadBalancer]
        end
    end

    PROM -->|scrape /actuator/prometheus| APP
    PROM -->|scrape| PG
    E -->|métricas CI/CD| PG
    AL -->|logs de pods| LOKI
    GRAF --> PROM
    GRAF --> LOKI
    EKS -.->|logs api y audit del plano de control| CW[CloudWatch Logs]
```

| Componente | Manifiesto | Exposición |
|---|---|---|
| msvc-ingrediente | `k8s/app/msvc-ingrediente.yaml` | LoadBalancer :80 |
| Prometheus | `k8s/observabilidad/prometheus.yaml` | Interno (port-forward) |
| Pushgateway | `k8s/observabilidad/pushgateway.yaml` | Interno |
| Loki | `k8s/observabilidad/loki.yaml` + `monitoring/loki/loki.yml` | Interno |
| Alloy | `k8s/observabilidad/alloy.yaml` | Interno |
| Grafana | `k8s/observabilidad/grafana.yaml` + `monitoring/grafana/provisioning/` | LoadBalancer :80, con usuario y clave |

Loki y Grafana usan los mismos archivos de `monitoring/` que Docker Compose. Así, el dashboard y las fuentes de datos son idénticos en local, en el runner y en EKS.

### Decisiones de diseño

- **Una réplica del microservicio:** la base H2 es embebida y local a cada pod. Con más réplicas, cada pod tendría datos distintos.
- **Rolling update con `maxUnavailable: 0`:** la versión anterior sigue atendiendo hasta que la nueva pasa la `readinessProbe`.
- **Probes de Actuator:** `startupProbe` y `livenessProbe` usan `/actuator/health/liveness`, y `readinessProbe` usa `/actuator/health/readiness`. Spring Boot los habilita automáticamente al detectar Kubernetes.
- **Descubrimiento automático:** Prometheus usa `kubernetes_sd_configs` y descubre cada pod del microservicio sin IPs fijas.
- **Mínimo privilegio:** Prometheus y Alloy usan un `Role` limitado al namespace `cocinapp`, no un `ClusterRole`.
- **Consola H2 desactivada** en EKS (`SPRING_H2_CONSOLE_ENABLED=false`), porque la API es pública.
- **Almacenamiento `emptyDir`:** Learner Lab no permite crear los roles IAM que necesita el driver EBS CSI. Los datos de demostración y las métricas se pierden si se recrea el pod.
- **Auditoría del plano de control:** los logs `api` y `audit` del clúster se envían a CloudWatch Logs (`cluster.yaml`).

## 2. Crear el clúster (una vez por sesión de trabajo)

Requisitos en el equipo: AWS CLI v2, `kubectl` y `eksctl`.

1. Iniciar el Learner Lab (**Start Lab**) y copiar las credenciales de **AWS Details → AWS CLI** en `~/.aws/credentials`.
2. Obtener el ID de cuenta:
   ```bash
   aws sts get-caller-identity --query Account --output text
   ```
3. Reemplazar `<ACCOUNT_ID>` en `k8s/cluster/cluster.yaml` (dos veces).
4. Crear el clúster (tarda 15–20 minutos):
   ```bash
   eksctl create cluster -f k8s/cluster/cluster.yaml
   kubectl get nodes
   ```

> **Alternativa por consola:** EKS → Create cluster → rol de clúster `LabRole`, subnets de `us-east-1a` y `us-east-1b`. Luego, en Compute → Add node group: rol `LabRole`, `t3.medium`, 2 nodos.

### Costo y limpieza

El plano de control de EKS, los nodos y los dos balanceadores consumen el presupuesto del Learner Lab aunque la sesión esté detenida. Al terminar de generar evidencias:

```bash
eksctl delete cluster -f k8s/cluster/cluster.yaml --disable-nodegroup-eviction
```

## 3. Configurar GitHub

En **Settings → Secrets and variables → Actions**:

| Tipo | Nombre | Valor |
|---|---|---|
| Secret | `AWS_ACCESS_KEY_ID` | Desde AWS Details del Learner Lab |
| Secret | `AWS_SECRET_ACCESS_KEY` | Desde AWS Details |
| Secret | `AWS_SESSION_TOKEN` | Desde AWS Details |
| Secret | `GRAFANA_ADMIN_PASSWORD` | Clave para el usuario `admin` de Grafana |
| Variable | `EKS_HABILITADO` | `true` (poner `false` cuando el laboratorio esté apagado) |
| Variable | `AWS_REGION` | `us-east-1` (opcional) |
| Variable | `EKS_CLUSTER` | `cocinapp-eks` (opcional) |

> Las credenciales del Learner Lab vencen al terminar la sesión (aprox. 4 horas). Antes de cada demostración hay que actualizar los tres secrets `AWS_*`. Si están vencidos, el paso **Verificar credenciales AWS** detiene el job con un mensaje claro.

**Imagen en GHCR:** el clúster descarga `ghcr.io/ianreyescollao/eva3-devops`. Para que no requiera credenciales, el paquete debe ser público (GitHub → Packages → eva3-devops → Package settings → Change visibility → Public). Si debe seguir privado, exportar `GHCR_PULL_USER` y `GHCR_PULL_TOKEN` (PAT con `read:packages`) antes de ejecutar el script.

## 4. Despliegue automatizado

El job `deploy-eks` de `.github/workflows/ci.yml` corre en cada push a `main` si `EKS_HABILITADO=true`, después de que `pruebas`, `docker` y `deploy` terminan con éxito. Solo se despliega una imagen que ya pasó JUnit, el Quality Gate de SonarCloud y Trivy.

`scripts/desplegar-eks.sh` realiza:

1. Crea el namespace, el secreto de Grafana y las ConfigMaps desde `monitoring/`.
2. Guarda la imagen en servicio, para un eventual rollback.
3. Aplica `k8s/` con la imagen `sha-<commit>` y registra el commit en `change-cause`.
4. Espera el rollout (`kubectl rollout status`).
5. Prueba de humo: `/actuator/health` y `/api/ingredientes`.
6. Verifica que Prometheus recolecta `up{job="msvc-ingrediente"} == 1` y que Loki recibe logs del pod.
7. Publica en el Pushgateway del clúster: cobertura, tiempo de despliegue, estado, ID de ejecución y marca de tiempo.
8. Escribe el resumen en GitHub Actions con las URLs de la API y de Grafana.

Si el paso 4 o el 5 falla, el script ejecuta `kubectl rollout undo`, publica `cicd_deployment_success 0` y termina con error. El pipeline queda en rojo y la versión anterior sigue en servicio.

Como el Pushgateway vive en el clúster, las métricas CI/CD de cada despliegue quedan disponibles en el dashboard de Grafana en EKS sin traslado manual.

### Ejecución manual (opcional)

```bash
aws eks update-kubeconfig --name cocinapp-eks --region us-east-1
export IMAGE=ghcr.io/ianreyescollao/eva3-devops:sha-<commit>
export GRAFANA_ADMIN_PASSWORD='<clave>'
./scripts/desplegar-eks.sh
```

## 5. Alertas configuradas

Definidas en la ConfigMap `prometheus-config` (`alertas.yml`). Se ven en Prometheus → **Alerts**.

| Alerta | Condición | Severidad |
|---|---|---|
| `MicroservicioCaido` | `up == 0` o sin pods durante 1 min | crítica |
| `ErroresHttp5xx` | más de 0,1 respuestas 5xx/s durante 2 min | alta |
| `EventosErrorEnLogs` | más de 5 eventos ERROR en 5 min | media |
| `DespliegueFallido` | `cicd_deployment_success == 0` | alta |

## 6. Pruebas de fallas

Workflow manual `.github/workflows/pruebas-fallas-eks.yml` (Actions → **Pruebas de fallas EKS** → Run workflow).

| Escenario | Qué hace | Resultado esperado |
|---|---|---|
| `despliegue-defectuoso` | Despliega una imagen inexistente con un timeout de 120 s | El rollout no termina, se ejecuta el rollback, el job verifica que la imagen anterior sigue activa y que `/actuator/health` responde UP |
| `caida-servicio` | Escala el microservicio a 0 réplicas | Prometheus activa `MicroservicioCaido`; luego se restaura a 1 réplica |

El escenario `despliegue-defectuoso` deja la serie `cicd_deployment_success{branch="prueba-fallas"} = 0` en el Pushgateway, visible en el dashboard. Para limpiarla después de capturar la evidencia:

```bash
kubectl -n cocinapp port-forward svc/pushgateway 9091:9091 &
curl -X DELETE http://localhost:9091/metrics/job/cicd/branch/prueba-fallas/entorno/eks
```

## 7. Evidencias a capturar

Guardar en `Evidencia/eks/`:

1. Salida de `eksctl create cluster` y `kubectl get nodes`.
2. Ejecución de Actions con el job **Despliegue en AWS EKS** en verde y su resumen (URLs, tiempo y cobertura).
3. `kubectl -n cocinapp get pods,svc` con todos los pods `Running`.
4. API respondiendo en `http://<hostname-elb>/api/ingredientes`.
5. Prometheus → Targets: `msvc-ingrediente` (pod descubierto) y `pushgateway` en UP.
6. Grafana en EKS: dashboard CocinApp con métricas de aplicación y métricas CI/CD de la ejecución.
7. Grafana → Explore → Loki: `{job="msvc-ingrediente", namespace="cocinapp"}`.
8. Prueba `despliegue-defectuoso`: job en verde, log del rollback y `kubectl rollout history`.
9. Prueba `caida-servicio`: alerta `MicroservicioCaido` en estado *Firing* en Prometheus.
10. CloudWatch → Log groups → `/aws/eks/cocinapp-eks/cluster` con logs de auditoría.

Para abrir Prometheus localmente:

```bash
kubectl -n cocinapp port-forward svc/prometheus 9090:9090
```
