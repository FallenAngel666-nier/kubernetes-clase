# Pruebas de aceptación — mini-nortelog

**Entorno:** Debian 13 (trixie) · Docker 26.1.5 · k3d 5.9.0 · kubectl 1.37.3 · k3s v1.37.3-k3s1
**Clúster:** mini-nortelog (1 server + 2 agents) · **Fecha:** 2026-12-04

Preparación común (una vez):

```bash
set -a; . ./.env; set +a
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "
CREATE TABLE IF NOT EXISTS envios(id serial primary key, tracking text, destino text, estado text);
INSERT INTO envios(tracking,destino,estado) VALUES
  ('NL-0001','Bilbao','en reparto'),('NL-0002','Pamplona','entregado'),('NL-0003','Oviedo','en tránsito');"
```

## P1. Autorreparación de la web

**Objetivo:** el Deployment repone un Pod eliminado sin intervención.

```bash
kubectl -n mini-nortelog get pods -l app=web -o wide
POD=$(kubectl -n mini-nortelog get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
kubectl -n mini-nortelog delete pod "$POD" --wait=false
kubectl -n mini-nortelog get pods -l app=web -w
```

**Salida:** _(pegar)_

**Resultado:** nuevo Pod `web-…` en Running en ~N s; el Deployment nunca baja de `2/2`.
**Captura:** `docs/img/p1.png`

## P2. Reparto de carga en envíos

**Objetivo:** comprobar que el Service reparte entre los 3 Pods.

```bash
for i in $(seq 1 12); do
  curl -s -H "Host: envios.nortelog.localhost" http://localhost:8080 | awk '/Hostname/ {print $2}'
done | sort | uniq -c
```

**Salida:** _(pegar)_

**Resultado:** 3 nombres de Pod distintos; el desbalance por keep-alive se explica en el texto.
**Captura:** `docs/img/p2.png`

## P3. Escalado

```bash
kubectl -n mini-nortelog scale deploy/envios --replicas=5
kubectl -n mini-nortelog rollout status deploy/envios
kubectl -n mini-nortelog get pods -l app=envios -o wide
kubectl -n mini-nortelog scale deploy/envios --replicas=2
sleep 5 && kubectl -n mini-nortelog get pods -l app=envios
kubectl -n mini-nortelog scale deploy/envios --replicas=3
```

**Salida:** _(pegar)_

**Resultado:** 5 Pods en los 3 nodos → 2 Pods → vuelta al estado del repo (3).

## P4. Actualización y vuelta atrás

```bash
docker pull traefik/whoami:v1.11.0 && k3d image import -c mini-nortelog --mode direct traefik/whoami:v1.11.0
kubectl -n mini-nortelog set image deploy/envios whoami=traefik/whoami:v1.11.0
kubectl -n mini-nortelog rollout status deploy/envios --timeout=120s
kubectl -n mini-nortelog rollout history deploy/envios
kubectl -n mini-nortelog rollout undo deploy/envios
kubectl -n mini-nortelog rollout status deploy/envios
kubectl apply -k k8s/ && kubectl -n mini-nortelog rollout status deploy/envios   # vuelve al pin del repo
```

**Salida:** _(pegar)_

**Resultado:** rolling update sin caída, historial con revisión 1 y 2, `undo` revierte y deja la
revisión 3. kubectl avisa de que el recurso se gestionó con `kubectl apply`, así que el estado
final se restaura de forma declarativa con `kubectl apply -k k8s/` (no con otro `set image`).

## P5. Caída de un nodo

```bash
k3d node stop k3d-mini-nortelog-agent-1
time kubectl -n mini-nortelog get nodes -w
kubectl -n mini-nortelog get pods -o wide -w
for h in web envios adminer; do printf '%-8s %s\n' "$h" "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: $h.nortelog.localhost" http://localhost:8080)"; done
k3d node start k3d-mini-nortelog-agent-1
kubectl -n mini-nortelog get nodes && kubectl -n mini-nortelog get pods -o wide
```

**Salida:** _(pegar)_

**Resultado y explicación:** el nodo pasa a `NotReady` en ~40 s; Traefik y los Pods de los nodos
sanos siguen sirviendo las 3 URLs; los Pods del nodo caído tardan hasta ~300 s en recrearse
(tolerancia por defecto a `node.kubernetes.io/unreachable`); el Pod de PostgreSQL queda `Pending`
si su PV es local a ese nodo, y se recupera al volver el nodo.

## P6. Persistencia en tres niveles

```bash
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT count(*) FROM envios;"
# a) borrar el Pod
kubectl -n mini-nortelog delete pod -l app=postgres
kubectl -n mini-nortelog rollout status deploy/postgres --timeout=120s
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT count(*) FROM envios;"
# b) parar y arrancar el clúster
make stop && make start
kubectl -n mini-nortelog wait --for=condition=Ready pod -l app=postgres --timeout=180s
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT count(*) FROM envios;"
# c) destruir y recrear
make destroy && make cluster secret deploy
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT * FROM envios;"
```

**Salida:** _(pegar las cuatro consultas)_

**Explicación.** `local-path` no es un volumen de red: crea una carpeta dentro del nodo
(`/var/lib/rancher/k3s/storage/...`) y un PV con `nodeAffinity` a ese nodo. Con k3d los nodos son
contenedores Docker, así que esa ruta vive en el **volumen Docker del nodo**
(`docker volume ls | grep mini-nortelog`). De ahí los tres resultados:

| Nivel | Qué se destruye | Datos |
|---|---|---|
| a) borrar el Pod | sólo el contenedor de PostgreSQL | **sobreviven** (mismo nodo, mismo volumen) |
| b) `make stop`/`start` | los contenedores se paran y arrancan | **sobreviven** (los volúmenes no se tocan) |
| c) `make destroy` | contenedores **y volúmenes** | **se pierden** (`relation does not exist`) |

Consecuencia extra: si el Pod se reprograma en **otro** nodo, recibirá un volumen nuevo y verá la
base de datos vacía.

## P7. Reconstrucción total

```bash
make destroy
time ( make cluster secret deploy test )
```

**Salida:** _(pegar tiempos)_

**Resultado:** de clúster borrado a las 3 URLs respondiendo en **N min** (con las imágenes ya en
caché local).
