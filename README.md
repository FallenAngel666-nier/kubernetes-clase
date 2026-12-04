# Mini-NorteLog en Kubernetes (k3d)

[![ci](https://github.com/FallenAngel666-nier/kubernetes-clase/actions/workflows/ci.yml/badge.svg)](https://github.com/FallenAngel666-nier/kubernetes-clase/actions/workflows/ci.yml)

Entorno Kubernetes reproducible y declarativo con los servicios mínimos de la empresa ficticia
NorteLog: web corporativa (nginx + ConfigMap), seguimiento de envíos (3 réplicas balanceadas),
PostgreSQL con datos persistentes y Adminer, publicado por el Ingress de Traefik que trae K3s
sobre un clúster k3d de 3 nodos, con pipeline que despliega en un clúster limpio.

> A reproducible three-node Kubernetes lab (k3d/K3s) deploying NorteLog's demo stack:
> nginx site from a ConfigMap, a 3-replica load-balanced tracker, a persistent PostgreSQL
> behind a Secret, and Adminer — all exposed through Traefik Ingress and validated in CI.

## Arquitectura

```text
NIVEL 1 — HOST (VM Debian 13 en libvirt)
┌────────────── tu equipo (navegador) ──────────────┐
│ http://web.nortelog.localhost:8080                │
│   ├─ túnel SSH:  ssh -N -L 8080:127.0.0.1:8080 …  │
│   └─ o LAN:      http://192.168.122.86:8080       │
└──────────────────────┬────────────────────────────┘
                       │ :8080
┌──────────────────────▼──── VM Debian 13 ──────────┐
│  Docker (docker.io)                               │
│  k3d-mini-nortelog-serverlb ── :8080 -> :80 ───┐  │
│  │   ├ k3d-mini-nortelog-server-0  (K3s server,│  │
│  │   │    Traefik, CoreDNS, local-path)        │  │
│  │   ├ k3d-mini-nortelog-agent-0               │  │
│  │   └ k3d-mini-nortelog-agent-1               │  │
│  └─────────────────────────────────────────────┘  │
└───────────────────────────────────────────────────┘

NIVEL 2 — DENTRO DEL CLÚSTER (namespace mini-nortelog)
serverlb ──> Traefik (IngressClass: traefik)
   ├─ web.nortelog.localhost     -> svc/web:80     -> deploy/web (2 pods nginx:1.28.3-alpine)
   │                                                    └─ cm/web-html -> index.html
   ├─ envios.nortelog.localhost  -> svc/envios:80  -> deploy/envios (3 pods whoami, probes /health)
   └─ adminer.nortelog.localhost -> svc/adminer:80 -> deploy/adminer (1 pod, ADMINER_DEFAULT_SERVER=postgres)
                                                        └─> svc/postgres:5432 -> deploy/postgres:17.12
                                                              ├─ secret/postgres-secret (desde .env, fuera de Git)
                                                              └─ pvc/postgres-data 1Gi (StorageClass local-path)
```

## Tecnologías

| Herramienta | Versión | Para qué |
|---|---|---|
| k3d | 5.9.0 | clúster Kubernetes local en contenedores Docker |
| K3s | v1.37.3-k3s1 | distribución ligera de Kubernetes (server + 2 agents) |
| Traefik | la de K3s | controlador de Ingress, sin instalar nada extra |
| nginx | 1.28.3-alpine | web corporativa servida desde un ConfigMap |
| traefik/whoami | 1.12.0 | seguimiento de envíos simulado (devuelve el nombre del Pod) |
| PostgreSQL | 17.12 | base de datos con PVC de 1 GiB (`local-path`) |
| Adminer | 5.5.1 | administración web de la base de datos |
| Kustomize | la de kubectl | agrupa y despliega todos los manifiestos |
| GitHub Actions | — | yamllint + kubeconform + gitleaks y despliegue real en k3d |

## Requisitos previos

- Docker 26.1.5 (`docker.io` de Debian 13), k3d 5.9.0, kubectl 1.37.3
- Probado en **Debian 13 (trixie)** sobre libvirt: 2 vCPU y 6 GB de RAM (mínimo real 4 GB)
- Puerto **8080** libre en el host

## Cómo levantarlo

```bash
cp .env.example .env      # ajustar credenciales
make cluster secret deploy test
```

| Objetivo | Qué hace |
|---|---|
| `make cluster` | crea el clúster desde `k3d/cluster.yaml` |
| `make secret` | crea `postgres-secret` desde `.env` (nunca desde un YAML en Git) |
| `make deploy` | `kubectl apply -k k8s/` y espera a que todo esté Ready |
| `make test` | comprueba que las 3 URLs responden |
| `make images` | descarga e importa las imágenes (modo offline) |
| `make stop` / `make start` | paran y arrancan el clúster sin borrarlo |
| `make destroy` | borra el clúster y sus volúmenes |

URLs (con el puerto 8080 accesible desde tu navegador):

- Web: <http://web.nortelog.localhost:8080>
- Envíos: <http://envios.nortelog.localhost:8080>
- Adminer: <http://adminer.nortelog.localhost:8080>

## Estructura del repositorio

```text
.
├── k3d/cluster.yaml            # el clúster como código
├── k8s/                        # un YAML por objeto, agrupados por kustomize
│   ├── namespace.yaml  ├── ingress.yaml  └── web/ envios/ postgres/ adminer/
├── Makefile                    # ciclo de vida completo
├── docs/adr/001-k3d.md         # por qué k3d
├── docs/pruebas.md             # las 7 pruebas con evidencias
├── runbooks/RB-01-…md          # despliegue desde cero
└── .github/workflows/ci.yml    # validación + despliegue real
```

## Pruebas realizadas

Autorreparación, reparto de carga, escalado, actualización con rollback, caída de nodo,
persistencia en tres niveles (pod, stop/start, destroy) y reconstrucción total cronometrada.
Detalle con comandos y salidas en [`docs/pruebas.md`](docs/pruebas.md).

## Limitaciones

No es un entorno de producción: los nodos de k3d son contenedores (sin kernel propio ni HA real
del control-plane), el almacenamiento `local-path` vive en el volumen Docker de un nodo concreto
(sin replicación ni backups), PostgreSQL corre con una sola réplica, el Secret va en claro en el
clúster, el Ingress sirve HTTP sin TLS y no hay políticas de red, RBAC propio ni observabilidad.

## Lo que he aprendido

Que el Ingress solo enruta a Services, no a Pods; que readiness y liveness responden preguntas
distintas y un mal liveness reinicia pods sanos; que `local-path` explica por qué los datos
sobreviven a un pod y no a un `destroy`; que `rollout undo` se apoya en los ReplicaSets que
conserva el historial; y que una pipeline que levanta un clúster limpio demuestra reproducibilidad
mucho mejor que cualquier captura de pantalla.

## Autor y licencia

Fallen · MIT (ver [LICENSE](LICENSE)).
Proyecto formativo: NorteLog es una empresa ficticia y los datos son inventados.
