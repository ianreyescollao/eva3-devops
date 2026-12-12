#!/usr/bin/env bash
# Pruebas de aceptacion de msvc-ingrediente
#
# Validan el comportamiento de la API desde el punto de vista del usuario
# (crear, consultar, actualizar y eliminar un ingrediente) sobre la imagen
# real ya construida. Si alguna falla, el pipeline se detiene y NO se
# despliega a produccion (deploy-eks depende del job que las ejecuta).
#
# Uso: ./scripts/pruebas-aceptacion.sh [URL_BASE]   (por defecto http://localhost:8080)

set -euo pipefail

BASE="${1:-http://localhost:8080}"
API="$BASE/api/ingredientes"
NOMBRE="Tomate-aceptacion-$(date +%s)"
APROBADAS=0

ok()    { APROBADAS=$((APROBADAS + 1)); echo "  [OK] $*"; }
falla() { echo "  [FALLA] $*"; echo "Pruebas aprobadas antes de la falla: $APROBADAS"; exit 1; }

# Ejecuta curl y deja el codigo HTTP en CODIGO y la respuesta en CUERPO
llamar() {
  local metodo="$1" url="$2" datos="${3:-}"
  local salida
  if [ -n "$datos" ]; then
    salida="$(curl -sS -w '\n%{http_code}' -X "$metodo" -H 'Content-Type: application/json' -d "$datos" "$url")"
  else
    salida="$(curl -sS -w '\n%{http_code}' -X "$metodo" "$url")"
  fi
  CODIGO="$(echo "$salida" | tail -n1)"
  CUERPO="$(echo "$salida" | sed '$d')"
}

echo "== Pruebas de aceptacion contra $BASE =="

# 1. El servicio esta sano
llamar GET "$BASE/actuator/health"
[ "$CODIGO" = 200 ] && echo "$CUERPO" | jq -e '.status == "UP"' >/dev/null \
  && ok "1. Health check responde UP" || falla "1. Health check (HTTP $CODIGO)"

# 2. Listar ingredientes devuelve una lista
llamar GET "$API"
[ "$CODIGO" = 200 ] && echo "$CUERPO" | jq -e 'type == "array"' >/dev/null \
  && ok "2. GET /api/ingredientes devuelve una lista" || falla "2. Listar ingredientes (HTTP $CODIGO)"

# 3. Crear un ingrediente
llamar POST "$API" "{\"nombreIngrediente\":\"$NOMBRE\",\"precioEstandarIngrediente\":500,\"precioExtraIngrediente\":200}"
[ "$CODIGO" = 201 ] || falla "3. Crear ingrediente: se esperaba HTTP 201 y llego $CODIGO"
ID="$(echo "$CUERPO" | jq -r '.idIngrediente')"
[ -n "$ID" ] && [ "$ID" != null ] || falla "3. Crear ingrediente: la respuesta no trae idIngrediente"
ok "3. POST crea el ingrediente (id $ID)"

# 4. Consultar el ingrediente creado
llamar GET "$API/$ID"
[ "$CODIGO" = 200 ] && echo "$CUERPO" | jq -e --arg n "$NOMBRE" '.nombreIngrediente == $n and .precioEstandarIngrediente == 500' >/dev/null \
  && ok "4. GET /{id} devuelve los datos guardados" || falla "4. Consultar por id (HTTP $CODIGO)"

# 5. Actualizar el precio
llamar PUT "$API/$ID" "{\"nombreIngrediente\":\"$NOMBRE\",\"precioEstandarIngrediente\":650,\"precioExtraIngrediente\":250}"
[ "$CODIGO" = 200 ] && echo "$CUERPO" | jq -e '.precioEstandarIngrediente == 650 and .precioExtraIngrediente == 250' >/dev/null \
  && ok "5. PUT actualiza los precios" || falla "5. Actualizar ingrediente (HTTP $CODIGO)"

# 6. Eliminar el ingrediente
llamar DELETE "$API/$ID"
[ "$CODIGO" = 204 ] && ok "6. DELETE elimina el ingrediente (HTTP 204)" || falla "6. Eliminar ingrediente (HTTP $CODIGO)"

# 7. El ingrediente ya no aparece en la lista
llamar GET "$API"
echo "$CUERPO" | jq -e --argjson id "$ID" 'all(.[]; .idIngrediente != $id)' >/dev/null \
  && ok "7. El ingrediente eliminado ya no aparece" || falla "7. El ingrediente sigue apareciendo tras eliminarlo"

echo "== $APROBADAS/7 pruebas de aceptacion aprobadas =="