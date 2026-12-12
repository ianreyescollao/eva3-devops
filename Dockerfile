# ---------- Etapa 1: compilacion ----------
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /app
# Primero solo el pom: si no cambian las dependencias, Docker reutiliza esta capa
COPY pom.xml .
RUN mvn -B dependency:go-offline
COPY src ./src
# Compila y ejecuta las pruebas unitarias dentro del contenedor
RUN mvn -B clean package

# ---------- Etapa 2: ejecucion ----------
FROM eclipse-temurin:21-jre
# Parches de seguridad del sistema operativo (Trivy bloquea HIGH/CRITICAL con fix disponible)
# y usuario sin privilegios con UID numerico (Kubernetes lo valida con runAsNonRoot)
RUN apt-get update \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --home-dir /app --shell /usr/sbin/nologin app
WORKDIR /app
COPY --from=build --chown=app:app /app/target/*.jar app.jar
# Carpeta de la base H2 con permisos para el usuario app
RUN mkdir -p /app/data && chown -R app:app /app
USER 10001
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]