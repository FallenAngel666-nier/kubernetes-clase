# RB-01 — Despliegue desde cero

Objetivo: pasar de una máquina sin clúster a las 3 URLs funcionando. Tiempo esperado: **4-6 min**
(la primera vez más, por la descarga de la imagen de K3s).

## Checklist

1. **Requisitos** — `docker version`, `k3d version`, `kubectl version --client`, puerto 8080 libre
   (`ss -ltnp | grep 8080`), RAM ≥ 4 GB (`free -h`).
2. **Credenciales** — `cp .env.example .env` y editar `POSTGRES_PASSWORD`.
3. **Clúster** — `make cluster` (~30 s medido). Verificar: `kubectl get nodes` → 3 nodos `Ready`.
4. **Secret** — `make secret`. Verificar: `kubectl -n mini-nortelog get secret postgres-secret`.
5. **Aplicación** — `make deploy` (~20-30 s medido con imágenes en caché, ~90 s la primera vez). Verificar: `kubectl -n mini-nortelog get pods` → todo
   `Running` y `READY` completo.
6. **Prueba** — `make test`. Esperado: `web -> HTTP 200`, `envios -> HTTP 200`, `adminer -> HTTP 200`.
7. **Navegador** — abrir las 3 URLs (con el puerto 8080 accesible: túnel SSH o `/etc/hosts`).
8. **Registro** — anotar tiempos reales y pegarlos en `docs/pruebas.md` (prueba 7).

## Si algo falla

| Paso | Síntoma | Acción |
|---|---|---|
| 1 | `docker: permission denied` | `sudo usermod -aG docker $USER` y volver a entrar por SSH |
| 3 | `port already in use` | liberar el 8080 o cambiar el puerto en `k3d/cluster.yaml` |
| 3 | Pods `Pending` / OOM | ampliar la VM (`virsh setmem`) o añadir swap |
| 4 | `CreateContainerConfigError` en postgres | faltó `make secret` (el orden importa) |
| 5 | `ImagePullBackOff` | `make images` para importar desde el Docker local |
| 6 | `404` en las 3 | Traefik no ve el Ingress: `kubectl -n mini-nortelog describe ingress mini-nortelog` |
| 6 | `000` (sin conexión) | el 8080 no llega al navegador: usar túnel SSH |

## Reversión

`make destroy` borra el clúster y sus volúmenes (**se pierden los datos**). `make stop` sólo lo
apaga y conserva todo.
