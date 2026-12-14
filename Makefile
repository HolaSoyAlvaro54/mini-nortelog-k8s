# mini-nortelog-k8s · ciclo de vida completo del clúster y de la aplicación
#
#   make help    muestra esta ayuda
#
SHELL := /bin/bash
.DEFAULT_GOAL := help

CLUSTER   ?= mini-nortelog
NAMESPACE ?= mini-nortelog
PORT      ?= 8080
ENV_FILE  ?= .env
K3D       ?= k3d
KUBECTL   ?= kubectl

# Imágenes con versión fija: nunca latest.
IMAGES := nginx:1.27.3 traefik/whoami:v1.10.3 postgres:16.4 adminer:4.8.1

.PHONY: help cluster secret deploy test images stop start destroy status urls

help: ## Muestra los objetivos disponibles
	@awk 'BEGIN {FS = ":.*## "; printf "\nmini-nortelog-k8s\n\nUso: make <objetivo>\n\n"} /^[a-zA-Z_-]+:.*?## / {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@printf "\n"

cluster: ## Crea el clúster k3d a partir de k3d/cluster.yaml
	$(K3D) cluster create --config k3d/cluster.yaml

secret: ## Crea el Secret de PostgreSQL a partir del .env
	@test -f $(ENV_FILE) || { echo "ERROR: falta $(ENV_FILE). Ejecuta: cp .env.example .env"; exit 1; }
	@set -a; . ./$(ENV_FILE); set +a; \
	for v in POSTGRES_USER POSTGRES_PASSWORD POSTGRES_DB; do \
		[ -n "$${!v}" ] || { echo "ERROR: $$v está vacío en $(ENV_FILE)"; exit 1; }; \
	done; \
	$(KUBECTL) get namespace $(NAMESPACE) >/dev/null 2>&1 || $(KUBECTL) create namespace $(NAMESPACE); \
	$(KUBECTL) -n $(NAMESPACE) create secret generic postgres-credentials \
		--from-literal=POSTGRES_USER="$$POSTGRES_USER" \
		--from-literal=POSTGRES_PASSWORD="$$POSTGRES_PASSWORD" \
		--from-literal=POSTGRES_DB="$$POSTGRES_DB" \
		--dry-run=client -o yaml | $(KUBECTL) apply -f -

deploy: ## Despliega con kubectl apply -k y espera a que todo esté listo
	@$(KUBECTL) -n $(NAMESPACE) get secret postgres-credentials >/dev/null 2>&1 || \
		{ echo "ERROR: falta el Secret. Ejecuta antes: make secret"; exit 1; }
	$(KUBECTL) apply -k k8s/system/
	$(KUBECTL) apply -k k8s/
	$(KUBECTL) -n $(NAMESPACE) rollout status deployment/web --timeout=300s
	$(KUBECTL) -n $(NAMESPACE) rollout status deployment/envios --timeout=300s
	$(KUBECTL) -n $(NAMESPACE) rollout status deployment/postgres --timeout=300s
	$(KUBECTL) -n $(NAMESPACE) rollout status deployment/adminer --timeout=300s
	$(KUBECTL) -n $(NAMESPACE) wait --for=condition=available deployment --all --timeout=300s
	@printf "\nTodo listo. Abre en el navegador:\n"
	@$(MAKE) --no-print-directory urls

test: ## Comprueba que las 3 URLs responden correctamente
	@fail=0; \
	for entry in "web.nortelog.localhost|NorteLog" "envios.nortelog.localhost|Hostname:" "adminer.nortelog.localhost|Adminer"; do \
		host="$${entry%%|*}"; needle="$${entry##*|}"; \
		url="http://$$host:$(PORT)/"; \
		body=$$(curl -fsS --retry 10 --retry-delay 3 --retry-connrefused --max-time 15 -H "Host: $$host" "http://localhost:$(PORT)/" 2>/dev/null || true); \
		if printf '%s' "$$body" | grep -q "$$needle"; then \
			printf '  \033[32mOK\033[0m    %-34s (%s)\n' "$$url" "$$needle"; \
		else \
			printf '  \033[31mFALLO\033[0m %-34s (no se encontró "%s")\n' "$$url" "$$needle"; \
			fail=1; \
		fi; \
	done; \
	[ $$fail -eq 0 ] && printf "\nLas 3 URLs responden correctamente.\n" || { printf "\nAlguna URL no responde.\n"; exit 1; }

images: ## Descarga las imágenes y las importa al clúster con k3d
	docker pull nginx:1.27.3
	docker pull traefik/whoami:v1.10.3
	docker pull postgres:16.4
	docker pull adminer:4.8.1
	@mkdir -p .images
	@for img in $(IMAGES); do \
		file=".images/$$(echo $$img | tr '/:' '__').tar"; \
		echo "Guardando $$img en $$file"; \
		docker save --platform linux/amd64 -o "$$file" "$$img"; \
	done
	$(K3D) image import --mode direct --cluster $(CLUSTER) .images/*.tar

stop: ## Para el clúster sin borrarlo (libera memoria en WSL)
	$(K3D) cluster stop $(CLUSTER)

start: ## Arranca de nuevo el clúster parado
	$(K3D) cluster start $(CLUSTER)

destroy: ## Borra el clúster y todos sus datos
	$(K3D) cluster delete $(CLUSTER)

status: ## Muestra el estado de los objetos del namespace
	$(KUBECTL) -n $(NAMESPACE) get deploy,svc,pods,pvc,ingress -o wide

urls: ## Muestra las URLs de la aplicación
	@printf '  Web      http://web.nortelog.localhost:%s\n' "$(PORT)"
	@printf '  Envíos   http://envios.nortelog.localhost:%s\n' "$(PORT)"
	@printf '  Adminer  http://adminer.nortelog.localhost:%s\n' "$(PORT)"