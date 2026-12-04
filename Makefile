SHELL      := /bin/bash
CLUSTER    := mini-nortelog
NAMESPACE  := mini-nortelog
IMAGES     := nginx:1.28.3-alpine traefik/whoami:v1.12.0 traefik/whoami:v1.11.0 postgres:17.12 adminer:5.5.1
URLS       := web envios adminer

-include .env
export

.PHONY: help cluster secret deploy test images stop start destroy status urls check-images lint

help:
	@echo "make cluster     crea el clúster desde k3d/cluster.yaml"
	@echo "make secret      crea/actualiza postgres-secret desde .env"
	@echo "make deploy      aplica k8s/ y espera a que todo esté Ready"
	@echo "make test        comprueba las 3 URLs por el Ingress"
	@echo "make images      descarga e importa las imágenes al clúster"
	@echo "make stop/start  para y arranca el clúster sin borrarlo"
	@echo "make destroy     borra el clúster y sus volúmenes"

cluster:
	k3d cluster create --config k3d/cluster.yaml

secret:
	@test -f .env || { echo "ERROR: falta .env (cp .env.example .env)"; exit 1; }
	@test -n "$(POSTGRES_PASSWORD)" || { echo "ERROR: POSTGRES_PASSWORD vacío en .env"; exit 1; }
	kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl create secret generic postgres-secret -n $(NAMESPACE) \
	  --from-literal=POSTGRES_USER="$(POSTGRES_USER)" \
	  --from-literal=POSTGRES_PASSWORD="$(POSTGRES_PASSWORD)" \
	  --from-literal=POSTGRES_DB="$(POSTGRES_DB)" \
	  --dry-run=client -o yaml \
	| kubectl label --local -f - app=postgres part-of=mini-nortelog -o yaml \
	| kubectl apply -f -

deploy:
	kubectl apply -k k8s/
	@for d in web envios postgres adminer; do \
	  kubectl -n $(NAMESPACE) rollout status deployment/$$d --timeout=180s || exit 1; \
	done
	kubectl -n $(NAMESPACE) wait --for=condition=Ready pod -l part-of=mini-nortelog --timeout=180s
	@$(MAKE) --no-print-directory urls

test:
	@set -e; for h in $(URLS); do \
	  code=$$(curl -s --retry 8 --retry-delay 2 --retry-all-errors --retry-connrefused -o /dev/null \
	              -w '%{http_code}' -H "Host: $$h.nortelog.localhost" http://localhost:8080); \
	  printf '%-8s -> HTTP %s\n' "$$h" "$$code"; \
	  [ "$$code" = "200" ] || { echo "FALLO en $$h"; exit 1; }; \
	done
	@curl -s --retry 8 --retry-delay 2 --retry-all-errors -H "Host: web.nortelog.localhost" http://localhost:8080 | grep -qi 'nortelog'
	@curl -s --retry 8 --retry-delay 2 --retry-all-errors -H "Host: envios.nortelog.localhost" http://localhost:8080 | grep -qi 'Hostname'
	@echo "OK: las 3 URLs responden"

images:
	@set -e; for img in $(IMAGES); do \
	  echo "==> $$img"; \
	  docker pull -q $$img || exit 1; \
	  ok=0; \
	  for i in 1 2 3; do \
	    if k3d image import -c $(CLUSTER) --mode direct $$img; then ok=1; break; fi; \
	    echo "  reintento $$i/3 de $$img"; sleep 3; \
	  done; \
	  [ $$ok = 1 ] || { echo "  FALLO al importar $$img"; exit 1; }; \
	done

check-images:
	@for img in $(IMAGES); do docker manifest inspect $$img >/dev/null && echo "OK  $$img" || echo "MAL $$img"; done

lint:
	@command -v yamllint >/dev/null && yamllint -c .yamllint.yml k8s/ k3d/ .github/ || echo "yamllint no instalado"
	@command -v kubeconform >/dev/null && kubeconform -strict -summary -kubernetes-version 1.37.3 $$(find k8s -name '*.yaml' ! -name 'kustomization.yaml' | sort) || echo "kubeconform no instalado"

stop:
	k3d cluster stop $(CLUSTER)

start:
	k3d cluster start $(CLUSTER)

status:
	k3d cluster list
	kubectl -n $(NAMESPACE) get deploy,po,svc,pvc,ingress

destroy:
	k3d cluster delete $(CLUSTER)

urls:
	@echo "Web:     http://web.nortelog.localhost:8080"
	@echo "Envios:  http://envios.nortelog.localhost:8080"
	@echo "Adminer: http://adminer.nortelog.localhost:8080"
