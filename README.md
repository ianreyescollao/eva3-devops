# eva3-devops — Observabilidad y pipeline CI/CD para msvc-ingrediente

**Asignatura:** DOY0101 – Ingeniería DevOps  
**Evaluación Parcial N.º 3:** Observabilidad y entornos reales en DevOps  
**Repositorio:** [eva3-devops](https://github.com/ianreyescollao/eva3-devops)

**Integrantes:**
- Ian Reyes Collao
- Joaquín Ferrada Castillo

> Documentación del trabajo implementado en la Evaluación 3: monitorización, seguridad, métricas CI/CD, despliegue simulado y despliegue en AWS EKS.

## Índice

1. [Descripción del proyecto](#1-descripción-del-proyecto)
2. [Tecnologías utilizadas](#2-tecnologías-utilizadas)
3. [Cómo ejecutar el proyecto](#3-cómo-ejecutar-el-proyecto)
4. [Contenerización](#4-contenerización)
5. [Orquestación](#5-orquestación)
6. [Pipeline CI/CD](#6-pipeline-cicd)
7. [Observabilidad y logs](#7-observabilidad-y-logs)
8. [Dashboard CI/CD](#8-dashboard-cicd)
9. [Calidad del software](#9-calidad-del-software)
10. [Seguridad y cumplimiento](#10-seguridad-y-cumplimiento)
11. [Bloqueo automático del pipeline](#11-bloqueo-automático-del-pipeline)
12. [Trazabilidad y estrategia de ramas](#12-trazabilidad-y-estrategia-de-ramas)
13. [Indicadores de evaluación](#13-indicadores-de-evaluación)
14. [Verificación y evidencias](#14-verificación-y-evidencias)
15. [Declaración de uso de inteligencia artificial](#15-declaración-de-uso-de-inteligencia-artificial)
16. [Conclusiones y reflexiones individuales](#16-conclusiones-y-reflexiones-individuales)

## 1. Descripción del proyecto

`msvc-ingrediente` es un microservicio REST del proyecto CocinApp que gestiona ingredientes y lotes de stock. Esta evaluación amplía el pipeline desarrollado en la Evaluación 2, incorporando observabilidad, métricas de desempeño y calidad, centralización de logs y controles automatizados de seguridad.

El pipeline automatiza pruebas, cobertura, análisis estático, construcción y escaneo de imágenes Docker, publicación en GHCR y despliegue simulado con validaciones de monitorización. La base de datos sigue siendo H2 en modo archivo.

### Endpoints principales

| Método | Ruta | Descripción |
|---|---|---|
| GET | `/api/ingredientes` | Lista ingredientes |
| GET | `/api/ingredientes/{id}` | Obtiene un ingrediente |
| POST | `/api/ingredientes` | Crea un ingrediente |
| PUT | `/api/ingredientes/{id}` | Actualiza un ingrediente |
| DELETE | `/api/ingredientes/{id}` | Elimina un ingrediente |
| POST | `/api/ingredientes/{idIngrediente}/lotes` | Registra un lote |
| GET | `/api/ingredientes/{idIngrediente}/lotes` | Lista lotes |
| GET | `/api/ingredientes/{idIngrediente}/stock` | Consulta stock |

## 2. Tecnologías utilizadas

| Área | Herramienta |
|---|---|
| Lenguaje y framework | Java 21, Spring Boot 4 |
| Build | Maven Wrapper |
| Base de datos | H2 en modo archivo |
| Pruebas | JUnit 5 |
| Cobertura | JaCoCo 0.8.14 |
| Calidad y análisis estático | SonarQube Cloud (SonarCloud) |
| Escaneo de imágenes | Trivy |
| Contenedores | Docker |
| Orquestación local / CI | Docker Compose |
| Orquestación en nube | Kubernetes en AWS EKS (eksctl, AWS Academy Learner Lab) |
| Auditoría del clúster | AWS CloudWatch Logs (api y audit) |
| Métricas de aplicación | Spring Boot Actuator y Micrometer |
| Recolección de métricas | Prometheus 3.5.0 |
| Visualización | Grafana 12.1.0 |
| Almacenamiento de logs | Loki 3.5.0 |
| Recolección de logs | Grafana Alloy 1.9.2 |
| Métricas de CI/CD | Prometheus Pushgateway 1.11.1 |
| Automatización | GitHub Actions |
| Registro de imágenes | GitHub Container Registry (GHCR) |

## 3. Cómo ejecutar el proyecto

### Requisitos

- Git y acceso al repositorio.
- Docker Desktop con Docker Compose v2.
- Java 21 para ejecutar Maven directamente en el equipo.

```bash
git clone https://github.com/ianreyescollao/eva3-devops.git
cd eva3-devops
git checkout develop
```

### Opción A: Maven

```bash
./mvnw spring-boot:run
```

En Windows PowerShell:

```powershell
.\mvnw.cmd spring-boot:run
```

### Opción B: Docker Compose (recomendada)

```bash
docker compose up -d --build
docker compose ps
curl http://localhost:8080/api/ingredientes
```

La API devuelve `[]` si no existen ingredientes. En PowerShell se puede utilizar `curl.exe` o Postman.

| Servicio | Dirección local |
|---|---|
| API | http://localhost:8080/api/ingredientes |
| Actuator Health | http://localhost:8080/actuator/health |
| Métricas Actuator | http://localhost:8080/actuator/prometheus |
| Prometheus | http://localhost:9090 |
| Targets de Prometheus | http://localhost:9090/targets |
| Grafana | http://localhost:3000 |
| Loki (estado) | http://localhost:3100/ready |
| Alloy | http://localhost:12345 |
| Pushgateway | http://localhost:9091 |

Para detener el entorno sin borrar los volúmenes:

```bash
docker compose down
```

**Advertencia:** `docker compose down -v` elimina los volúmenes, incluidos los datos H2 y de monitorización.

### Pruebas y cobertura

```powershell
.\mvnw.cmd clean verify
```

En Linux: `./mvnw clean verify`. El reporte HTML está en `target/site/jacoco/index.html` y el XML en `target/site/jacoco/jacoco.xml`.

## 4. Contenerización

Se conserva la estrategia de Dockerfile multi-stage de la evaluación anterior: una etapa Maven con Java 21 construye el JAR y una etapa de ejecución con JRE 21 contiene la aplicación. El `.dockerignore` reduce el contexto de construcción. Las imágenes se escanean con Trivy antes de publicarse.

## 5. Orquestación

`docker-compose.yml` define seis servicios en la red `backend`:

| Servicio | Función |
|---|---|
| `msvc-ingrediente` | API REST y base de datos H2 embebida |
| `prometheus` | Recolección de métricas |
| `grafana` | Dashboards y consulta de logs |
| `loki` | Almacenamiento centralizado de logs |
| `alloy` | Recolección de logs de Docker |
| `pushgateway` | Recepción de métricas de trabajos CI/CD |

El microservicio utiliza `h2-data:/app/data`, política `unless-stopped`, límites de 1 CPU y 768 MB, reservas de 0,5 CPU y 384 MB y `-XX:MaxRAMPercentage=75.0`. Los servicios de observabilidad exponen sus puertos en localhost. Los volúmenes permiten conservar datos de monitorización entre reinicios normales.

### 5.1 AWS EKS

El microservicio y el stack de observabilidad (Prometheus, Pushgateway, Loki, Alloy y Grafana) se despliegan en el namespace `cocinapp` de un clúster AWS EKS creado en AWS Academy Learner Lab.

| Elemento | Archivo |
|---|---|
| Definición del clúster (eksctl, rol `LabRole`) | `k8s/cluster/cluster.yaml` |
| Microservicio: Deployment con probes de Actuator, rolling update y LoadBalancer | `k8s/app/msvc-ingrediente.yaml` |
| Observabilidad en Kubernetes | `k8s/observabilidad/` |
| Despliegue con validaciones y rollback | `scripts/desplegar-eks.sh` |
| Pruebas de fallas controladas | `.github/workflows/pruebas-fallas-eks.yml` |

Prometheus descubre los pods automáticamente (`kubernetes_sd_configs`) y Alloy lee sus logs desde la API de Kubernetes. Loki y Grafana reutilizan la configuración de `monitoring/`. La guía completa (creación del clúster, secrets, costos, alertas y evidencias) está en [`docs/despliegue-eks.md`](docs/despliegue-eks.md).

## 6. Pipeline CI/CD

Archivo: `.github/workflows/ci.yml`.

```mermaid
flowchart TD
    A[Push o Pull Request] --> B[JUnit y JaCoCo]
    B --> C[SonarCloud cuando corresponde]
    C --> D[Build Docker]
    D --> E[Escaneo Trivy]
    E --> F[Publicación GHCR en push]
    F --> G[Despliegue simulado en develop o main]
    G --> H[Pruebas de humo y observabilidad]
    H --> I[Métricas CI/CD y artefactos]
    I -->|push a main| J[Despliegue en AWS EKS]
    J --> K[Rollout, pruebas de humo, Prometheus y Loki]
    K --> L[Métricas CI/CD en Pushgateway del clúster]
    K -->|Fallo| R[Rollback automático]
    R --> X
    B -->|Fallo| X[Pipeline detenido]
    C -->|Fallo| X
    E -->|Fallo| X
```

| Evento | Validaciones |
|---|---|
| Push a feature/** o hotfix/** | JUnit, JaCoCo, build, Trivy y publicación de imagen si aprueba |
| PR hacia develop o main | Pruebas, cobertura, SonarCloud con Quality Gate, build y Trivy; sin publicación ni despliegue |
| Push a develop | Pruebas, cobertura, build, Trivy, publicación y despliegue simulado |
| Push a main | Igual que develop, con análisis SonarCloud y espera del Quality Gate; luego despliegue en AWS EKS si `EKS_HABILITADO=true` |

### Job 1: `pruebas`

- Configura Java 21 y ejecuta `./mvnw clean verify`.
- Extrae la cobertura de líneas del XML JaCoCo y la entrega como output al job de despliegue.
- Publica el artefacto `reporte-jacoco`.
- Ejecuta SonarCloud en PR y push a main con `-Dsonar.qualitygate.wait=true`.

### Job 2: `docker`

Depende de `pruebas`. Construye la imagen localmente con Buildx, ejecuta Trivy, conserva `reporte-trivy` y publica en GHCR únicamente en push exitosos. Etiquetas: `sha-<commit completo>`, rama y `latest` para la rama principal.

Registro: `ghcr.io/ianreyescollao/eva3-devops`.

### Job 3: `deploy`

Depende de `docker` y solo se ejecuta en push a develop o main. Descarga la imagen del SHA exacto y las imágenes de monitorización, levanta Docker Compose sin recompilar y verifica:

- Disponibilidad de la API.
- Recolección de métricas por Prometheus.
- Disponibilidad de Grafana, Loki, Alloy y Pushgateway.
- Recepción efectiva de logs del microservicio en Loki.
- Recepción de métricas CI/CD en Prometheus.

Genera el resumen de métricas y el artefacto `reporte-metricas-cicd`. Finalmente elimina el entorno temporal con `docker compose down -v`, incluso si falla una validación. Los entornos GitHub son `desarrollo` y `produccion`; este job valida el despliegue en el runner antes de pasar a la nube.

### Job 4: `deploy-eks`

Depende de `pruebas`, `docker` y `deploy`, y solo se ejecuta en push a main con la variable `EKS_HABILITADO=true`. Usa el entorno GitHub `produccion-eks` y un grupo de concurrencia que impide dos despliegues simultáneos.

1. Verifica las credenciales del Learner Lab (`aws sts get-caller-identity`).
2. Configura `kubectl` con `aws eks update-kubeconfig`.
3. Ejecuta `scripts/desplegar-eks.sh` con la imagen `sha-<commit>` que ya pasó Trivy.
4. Publica el artefacto `estado-eks` con deployments, pods, servicios, historial de rollout y eventos.

Si el microservicio no queda listo o falla la prueba de humo, el script ejecuta `kubectl rollout undo` y el job termina en error. Detalle en [`docs/despliegue-eks.md`](docs/despliegue-eks.md).

## 7. Observabilidad y logs

```mermaid
flowchart LR
    A[Spring Boot Actuator / Micrometer] --> P[Prometheus]
    C[GitHub Actions] --> G[Pushgateway]
    G --> P
    D[Logs Docker] --> L[Alloy]
    L --> K[Loki]
    P --> F[Grafana]
    K --> F
```

Actuator expone `health`, `info`, `metrics` y `prometheus`. Prometheus consulta el endpoint `/actuator/prometheus` cada 15 segundos. Alloy recoge logs de Docker y los envía a Loki; Grafana consulta Prometheus y Loki como fuentes de datos.

| Archivo | Función |
|---|---|
| `monitoring/prometheus/prometheus.yml` | Targets e intervalo de recolección |
| `monitoring/grafana/provisioning/` | Aprovisionamiento de fuentes y dashboards |
| `monitoring/grafana/provisioning/dashboards/cocinapp.json` | Dashboard de CocinApp |
| `monitoring/loki/loki.yml` | Configuración de Loki |
| `monitoring/alloy/config.alloy` | Recolección y envío de logs |

Consultas de ejemplo:

```promql
up{job="msvc-ingrediente"}
process_cpu_usage{job="msvc-ingrediente"} * 100
sum(jvm_memory_used_bytes{job="msvc-ingrediente"})
sum(logback_events_total{job="msvc-ingrediente",level="error"})
```

En Grafana Explore, seleccionando Loki:

```logql
{job="msvc-ingrediente"}
```

## 8. Dashboard CI/CD

Dashboard: **CocinApp - Monitorizacion y CI/CD**. Contiene 12 paneles: disponibilidad, CPU, memoria JVM, peticiones HTTP, eventos ERROR, uptime, históricos de CPU y memoria, cobertura JaCoCo, tiempo de despliegue, estado de despliegue e ID de ejecución.

### Métricas del pipeline

| Métrica | Significado |
|---|---|
| `cicd_test_coverage_percent` | Cobertura de líneas JaCoCo |
| `cicd_deployment_duration_seconds` | Tiempo desde el inicio del despliegue hasta disponibilidad de la API |
| `cicd_deployment_success` | Valor 1 para despliegue y validaciones exitosas |
| `cicd_pipeline_run_id` | Identificador de ejecución GitHub Actions |
| `cicd_deployment_timestamp_seconds` | Momento del último despliegue en EKS |

El runner genera `metricas-cicd.prom`, lo envía automáticamente a su Pushgateway y verifica los valores mediante Prometheus. El artefacto permite trasladar los resultados al entorno local.

En EKS el traslado es automático: `deploy-eks` publica las métricas en el Pushgateway del clúster con las etiquetas `branch` y `entorno=eks`, y el dashboard de Grafana en EKS muestra la cobertura, el tiempo y el estado de cada despliegue de producción. Además se registra `cicd_deployment_timestamp_seconds`, y un despliegue fallido queda como `cicd_deployment_success 0`.

### Visualización local de métricas reales

Descargar `reporte-metricas-cicd` desde la ejecución exitosa de Actions, descomprimirlo y ejecutar desde la carpeta que contiene el archivo:

```powershell
curl.exe -f -X PUT -H "Content-Type: text/plain" --data-binary "@metricas-cicd.prom" "http://localhost:9091/metrics/job/cicd/branch/develop"
```

Esperar el siguiente scrape de Prometheus y abrir el dashboard en Grafana. Usar la etiqueta de rama correspondiente a la ejecución descargada.

### Resultados registrados

| Indicador | Resultado observado |
|---|---:|
| Disponibilidad | UP |
| CPU | 0,820 % |
| Memoria JVM | 147 MiB |
| Peticiones HTTP acumuladas | 102 |
| Eventos ERROR acumulados | 0 |
| Tiempo de funcionamiento | 25,9 minutos |
| Cobertura de líneas JaCoCo | 47,94 % |
| Tiempo de despliegue simulado | 20 segundos |
| Estado | EXITOSO |
| ID de ejecución | [46230422381](https://github.com/ianreyescollao/eva3-devops/actions/runs/46230422381) |

Los valores de aplicación corresponden a una captura local; las métricas CI/CD provienen del artefacto de la ejecución indicada. No representan un despliegue en AWS ni un objetivo permanente de rendimiento.

## 9. Calidad del software

JUnit valida el comportamiento de la aplicación; JaCoCo mide cobertura; SonarCloud analiza calidad y seguridad del código. El Quality Gate se espera en los análisis de PR y main. La protección de ramas exige checks obligatorios antes de integrar cambios.

Proyecto SonarCloud: `ianreyescollao_eva3-devops`. La cobertura global de líneas registrada (47,94 %) no debe confundirse con la cobertura de código nuevo mostrada en un PR.

## 10. Seguridad y cumplimiento

| Control | Implementación |
|---|---|
| SAST y Quality Gate | SonarCloud |
| Vulnerabilidades de imagen | Trivy, severidades HIGH y CRITICAL |
| Bloqueo de vulnerabilidades | `exit-code: '1'`, análisis de OS y librerías, incluye vulnerabilidades sin corrección |
| Evidencia de seguridad | Artefacto `reporte-trivy` y logs |
| Integridad de acciones | Acciones fijadas a SHA completo |
| Permisos mínimos | Permisos definidos por job |
| Secretos | `SONAR_TOKEN` y `GITHUB_TOKEN` |
| Protección de integración | Checks requeridos en GitHub |

Estos controles corresponden a políticas técnicas automatizadas; no constituyen una certificación normativa externa.

## 11. Bloqueo automático del pipeline

Evidencia: [Pull Request #7](https://github.com/ianreyescollao/eva3-devops/pull/7), rama `feature/prueba-bloqueo-pipeline`.

1. Se creó temporalmente `PipelineBloqueoTest.java` con una aserción `assertTrue(false, ...)`.
2. JUnit falló tanto en push como en pull request.
3. Los jobs dependientes de construcción y despliegue quedaron omitidos.
4. GitHub bloqueó el merge por checks obligatorios fallidos.
5. Se eliminó la prueba intencional en un segundo commit.
6. Las validaciones volvieron a aprobar, incluyendo Quality Gate y Trivy, permitiendo la integración.

La prueba demuestra el bloqueo ante una falla de calidad. Trivy también está configurado para detener la publicación ante vulnerabilidades HIGH o CRITICAL; este caso no equivale a una demostración independiente de un fallo de Trivy.

### Rollback automático en EKS

`scripts/desplegar-eks.sh` protege el entorno productivo: si la nueva versión no pasa la `readinessProbe` dentro del tiempo límite o falla la prueba de humo, se restaura la revisión anterior y el pipeline se detiene. Gracias a `maxUnavailable: 0`, la versión anterior no deja de atender durante el intento.

El workflow manual **Pruebas de fallas EKS** demuestra dos escenarios:

| Escenario | Resultado esperado |
|---|---|
| `despliegue-defectuoso` | Imagen inexistente → rollout fallido → rollback → servicio UP con la imagen anterior |
| `caida-servicio` | Microservicio en 0 réplicas → alerta `MicroservicioCaido` activa en Prometheus → restauración |

## 12. Trazabilidad y estrategia de ramas

```text
feature/* → Pull Request → develop → Pull Request de release → main
```

- `main`: rama estable.
- `develop`: integración de funcionalidades.
- `feature/*`: implementación por tarea y validación mediante PR.

| PR | Cambio |
|---|---|
| [#1](https://github.com/ianreyescollao/eva3-devops/pull/1) | Configuración SonarCloud para EVA3 |
| [#4](https://github.com/ianreyescollao/eva3-devops/pull/4) | Monitorización con Grafana |
| [#5](https://github.com/ianreyescollao/eva3-devops/pull/5) | Monitorización de logs con Loki |
| [#6](https://github.com/ianreyescollao/eva3-devops/pull/6) | Seguridad con Trivy |
| [#7](https://github.com/ianreyescollao/eva3-devops/pull/7) | Prueba de bloqueo y recuperación |
| [#8](https://github.com/ianreyescollao/eva3-devops/pull/8) | Dashboard CI/CD con cobertura y despliegue |

Actuator y Prometheus también forman parte de la implementación.

La trazabilidad relaciona rama, PR, commit SHA, ejecución Actions, reportes JaCoCo/Trivy/métricas, imagen GHCR y registro del despliegue simulado.

## 13. Indicadores de evaluación

| Indicador | Ponderación | Evidencia del trabajo realizado |
|---|---:|---|
| IE1 – Monitorización, logs, métricas, errores y disponibilidad | 20 % | Implementado para msvc-ingrediente con Actuator, Prometheus, Grafana, Loki y Alloy |
| IE2 – Orquestación en nube con monitorización y trazabilidad | 20 % | Despliegue automatizado en AWS EKS desde el pipeline, con Prometheus, Loki, Alloy, Grafana y Pushgateway configurados en el clúster; trazabilidad por SHA y `change-cause`; precedido por el despliegue simulado con Docker Compose |
| IE3 – Dashboard de métricas clave integrado al CI/CD | 10 % | Dashboard operativo en local y en EKS; en EKS las métricas CI/CD se publican automáticamente en cada despliegue |
| IE4 – Documentación e integración de herramientas | 10 % | Documentación de la integración de herramientas en el pipeline CI/CD |
| IE5 – Políticas de cumplimiento automatizadas | 20 % | SonarCloud, Trivy, protección de ramas y controles de seguridad |
| IE6 – Interrupción automática ante falla crítica de seguridad o calidad | 20 % | Bloqueo por calidad demostrado en PR #7; control Trivy configurado; rollback automático en EKS demostrado con el workflow de pruebas de fallas |

La tabla relaciona las evidencias disponibles con los indicadores de la rúbrica; no asigna una calificación.

## 14. Verificación y evidencias

| Qué verificar | Dónde |
|---|---|
| API y Actuator | Postman o navegador, puerto 8080 |
| Targets UP | Prometheus `/targets` |
| Logs del microservicio | Grafana Explore / Loki |
| Dashboard completo | Grafana / CocinApp |
| Pruebas, cobertura y seguridad | GitHub Actions y artefactos |
| Bloqueo y recuperación | PR #7, commits y checks |
| Métricas reales del pipeline | Resumen Actions y `reporte-metricas-cicd` |
| Imagen publicada | GHCR, etiqueta SHA |
| Despliegue en EKS | Job `deploy-eks`, resumen de Actions y artefacto `estado-eks` |
| Recursos del clúster | `kubectl -n cocinapp get pods,svc` |
| Dashboard en la nube | Grafana por LoadBalancer de EKS |
| Alertas | Prometheus → Alerts |
| Rollback y detección de caídas | Workflow **Pruebas de fallas EKS** |
| Auditoría del plano de control | CloudWatch Logs `/aws/eks/cocinapp-eks/cluster` |
| Capturas | `Evidencia/eks/` |


## 15. Declaración de uso de inteligencia artificial

| Herramienta | Uso | Partes del proyecto |
|---|---|---|
| Claude (Anthropic), modelo Claude Opus 5.5 | Apoyo en la redacción de manifiestos Kubernetes, del script `scripts/desplegar-eks.sh`, del job `deploy-eks`, del workflow de pruebas de fallas y de la documentación de EKS (`docs/despliegue-eks.md` y secciones 5.1, 6, 8, 11, 13 y 14 de este README) | Despliegue en AWS EKS y documentación asociada |

Criterios aplicados:

- Todo el contenido generado fue revisado por el equipo antes de integrarse mediante Pull Request.
- La configuración se validó ejecutando el pipeline y las pruebas de fallas sobre el clúster EKS; las evidencias están en `Evidencia/eks/`.
- Las decisiones de diseño (una réplica por el uso de H2, `emptyDir` por las restricciones de IAM del Learner Lab, exposición de API y Grafana por LoadBalancer) fueron revisadas y aceptadas por el equipo.

Referencia: Anthropic. (2026). *Claude* (modelo Claude Opus 5.5) [Modelo de lenguaje de gran tamaño]. https://claude.ai

## 16. Conclusiones y reflexiones individuales

### Conclusión del equipo

La Evaluación 3 extendió el pipeline de la Evaluación 2 desde un flujo que solo construía y desplegaba a uno que también observa y protege. El microservicio expone métricas con Actuator, Prometheus las recolecta, Loki centraliza los logs y Grafana reúne en un dashboard tanto el estado de la aplicación como los indicadores del propio pipeline. SonarCloud, Trivy y la protección de ramas impiden que un cambio con fallas de calidad o vulnerabilidades críticas llegue a `main`, y el rollback automático en EKS impide que una versión que no levanta reemplace a la que está en servicio.

El aprendizaje principal fue que la observabilidad no se agrega al final: hay que diseñarla junto con el despliegue. Que Prometheus descubra los pods por sí solo, o que el pipeline verifique que llegan métricas y logs antes de dar un despliegue por exitoso, convierte el monitoreo en una condición de calidad y no solo en una pantalla para mirar.

### Reflexión individual – Ian Reyes Collao

Mi trabajo se concentró en la observabilidad y la seguridad del pipeline: Actuator y Micrometer, Prometheus, Grafana, Loki con Alloy, el escaneo con Trivy, el dashboard con métricas CI/CD y la prueba de bloqueo del pipeline. Lo que más me costó fue lograr que el pipeline no solo levantara los servicios, sino que comprobara que realmente funcionaban: que Prometheus tuviera el target arriba y que Loki recibiera logs del contenedor. Al principio confiaba en que si el contenedor arrancaba todo estaba bien, y aprendí que eso no basta.

También me quedó claro el valor de las reglas de calidad automáticas. Fijar las acciones a un SHA parecía un detalle hasta que SonarCloud lo marcó como riesgo, y la prueba intencional del PR #7 me mostró en la práctica cómo un check obligatorio detiene una integración. Como mejora pendiente, me gustaría demostrar el bloqueo de Trivy con una imagen vulnerable real y no solo dejarlo configurado.

### Reflexión individual – Joaquín Ferrada Castillo

Mi aporte en esta evaluación fue llevar el proyecto a un entorno real: el despliegue en AWS EKS, su automatización dentro del pipeline, el rollback automático y las pruebas de fallas, además de la documentación de esa parte. En la Evaluación 2 había trabajado con Docker Compose, y pasar a Kubernetes me obligó a pensar en cosas que antes no aparecían, como las probes de salud, la estrategia de actualización y los permisos mínimos que necesita cada componente.

Trabajar con AWS Academy también fue un aprendizaje: no poder crear roles IAM, que las credenciales venzan cada pocas horas y que el clúster consuma presupuesto aunque no se use obligan a tomar decisiones prácticas, como usar `LabRole`, habilitar el despliegue con una variable y borrar el clúster al terminar. Lo que más valoro es la prueba de despliegue defectuoso: ver que una imagen rota no deja sin servicio a los usuarios, porque Kubernetes mantiene la versión anterior y el pipeline la restaura, me dio confianza en que el proceso protege producción y no solo la documenta.
