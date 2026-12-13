SHELL := /bin/bash
.DEFAULT_GOAL := help

COMPOSE ?= docker compose

# Optional overrides: `make up N=5 ALG=least_conn`
N   ?=
ALG ?=
ifneq ($(strip $(N)),)
export APP_REPLICAS := $(N)
endif
ifneq ($(strip $(ALG)),)
export LB_ALGORITHM := $(ALG)
endif

# Load-test knobs for `make bench`
REQUESTS    ?= 2000
CONCURRENCY ?= 20
URL_PATH    ?= /farm/whoami.php
COOKIE      ?=

.PHONY: help up down clean restart scale lb ps logs bench smoke slow drain undrain failover metrics cert config

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo
	@echo "  Variables: N=<nodes>  ALG=round_robin|least_conn|ip_hash|cookie"
	@echo "             REQUESTS=$(REQUESTS) CONCURRENCY=$(CONCURRENCY) URL_PATH=$(URL_PATH) COOKIE=name=value"

.env:
	@cp .env.example .env
	@echo "Created .env from .env.example (edit it to change ports and passwords)."

up: .env ## Build and start the whole stack, install WordPress
	$(COMPOSE) up -d --build --wait
	$(COMPOSE) run --rm wp-setup
	@source .env; echo; \
	  echo "  WordPress     $${SITE_URL:-https://localhost}/"; \
	  echo "  Farm (diag)   $${SITE_URL:-https://localhost}/farm/"; \
	  echo "  nginx status  $${SITE_URL:-https://localhost}/lb-status"; \
	  echo "  Backends: $$($(COMPOSE) ps -q app | wc -l)   Algorithm: $$($(COMPOSE) exec -T lb printenv LB_ALGORITHM)"

down: ## Stop and remove containers (keeps data volumes)
	$(COMPOSE) --profile setup --profile metrics down --remove-orphans

clean: ## Remove containers, volumes (DB, WordPress, certificate, metrics) and locally built images
	$(COMPOSE) --profile setup --profile metrics down --volumes --remove-orphans --rmi local

restart: down up ## Recreate the stack

scale: .env ## Change the number of backend nodes: make scale N=4
	@test -n "$(N)" || { echo "usage: make scale N=<nodes>"; exit 2; }
	$(COMPOSE) up -d --no-deps --no-recreate --wait --scale app=$(N) app
	$(COMPOSE) exec -T lb nginx -s reload
	@echo "Backends: $$($(COMPOSE) ps -q app | wc -l)"

lb: .env ## Switch balancing algorithm: make lb ALG=least_conn
	@case "$(ALG)" in round_robin|least_conn|ip_hash|cookie) ;; \
	  *) echo "usage: make lb ALG=round_robin|least_conn|ip_hash|cookie"; exit 2 ;; esac
	$(COMPOSE) up -d --no-deps --wait lb
	@echo "Algorithm: $$($(COMPOSE) exec -T lb printenv LB_ALGORITHM)"

ps: ## Show containers
	$(COMPOSE) ps

logs: ## Follow logs (all services, or S=<service>)
	$(COMPOSE) logs -f --tail=100 $(S)

bench: ## Load test the farm with ab and show the per-node distribution
	REQUESTS=$(REQUESTS) CONCURRENCY=$(CONCURRENCY) URL_PATH='$(URL_PATH)' COOKIE='$(COOKIE)' ./scripts/bench.sh

smoke: ## Smoke test: HTTPS, WordPress and distribution over >1 node
	./scripts/smoke.sh

slow: ## Add latency to one node: make slow NODE=1 MS=200 (MS=0 to reset)
	@test -n "$(NODE)" || { echo "usage: make slow NODE=<index> MS=<milliseconds>"; exit 2; }
	$(COMPOSE) exec -T --index $(NODE) app sh -c 'echo $(or $(MS),0) > /tmp/delay_ms'
	@echo "app #$(NODE) now adds $(or $(MS),0) ms per request"

drain: ## Take one node out of rotation gracefully: make drain NODE=2
	@test -n "$(NODE)" || { echo "usage: make drain NODE=<index>"; exit 2; }
	$(COMPOSE) exec -T --index $(NODE) app touch /tmp/drain
	@echo "app #$(NODE) is draining: it answers 503 and nginx sends its traffic elsewhere"

undrain: ## Put a drained node back in rotation: make undrain NODE=2
	@test -n "$(NODE)" || { echo "usage: make undrain NODE=<index>"; exit 2; }
	$(COMPOSE) exec -T --index $(NODE) app rm -f /tmp/drain
	@echo "app #$(NODE) is back (nginx retries it within fail_timeout, 5 s)"

failover: ## Kill a node, then drain one: every request must still succeed
	./scripts/failover.sh

metrics: .env ## Start Prometheus and Grafana (optional profile) next to the stack
	@$(COMPOSE) ps --status running -q lb | grep -q . || { echo "metrics: the stack is not running (try: make up)"; exit 1; }
	@# --no-deps: bringing up the exporter's dependencies would reset app to APP_REPLICAS
	$(COMPOSE) --profile metrics up -d --no-deps --wait nginx-exporter prometheus grafana
	@source .env; echo; \
	  echo "  Grafana     http://localhost:$${GRAFANA_PORT:-3000}/  (dashboard \"Web farm\")"; \
	  echo "  Prometheus  http://localhost:$${PROMETHEUS_PORT:-9090}/targets"

cert: ## Copy the generated certificate to ./tls.crt (to inspect or trust it)
	$(COMPOSE) cp lb:/etc/nginx/certs/tls.crt ./tls.crt
	@openssl x509 -in tls.crt -noout -subject -ext subjectAltName -enddate

config: .env ## Validate and print the resolved compose file
	$(COMPOSE) config
