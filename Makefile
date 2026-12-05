SHELL := /bin/sh

COMPOSE ?= docker compose
BUILD_SERVICES ?= identity parcel pricing merchant realtime ai-assistant notification-worker webhook-worker web
BUILD_FLAGS ?=
MIGRATE_IMAGE ?= migrate/migrate:v4.18.3
MIGRATE_RUN = docker run --rm \
	-v "$(CURDIR)/migrations:/migrations:ro" \
	-v "$(CURDIR)/scripts/migrate.sh:/usr/local/bin/migrate-all:ro" \
	--entrypoint /usr/local/bin/migrate-all \
	-e DATABASE_URL -e DATABASE_URL_DIRECT -e APP_ENV -e ALLOW_PRODUCTION_ROLLBACK -e MIGRATE_SERVICES \
	$(MIGRATE_IMAGE)

.PHONY: help build up up-build down logs preflight project-name require-images ensure-postgres bootstrap-db migrate migrate-remote migrate-down migrate-status migrate-create storage-up storage-down db-audit db-backup db-backup-remote db-restore proof-transfer proof-transfer-apply proof-reconcile db-verify prune-retention prune-retention-apply outbox-failed outbox-replay outbox-expire merchant-api-pdf db-reset seed seed-parcels seed-demo check-routes check-openapi test test-db test-storage test-pooled test-access coverage coverage-merchant email-preview email-send-preview seed-merchant

help:
	@echo "Targets:"
	@echo "  make build          build all application images without starting them"
	@echo "  make up             start existing images, migrate, and verify gateway routes"
	@echo "  make up-build       build images, then run the full make up workflow"
	@echo "  make down           stop the stack without deleting data"
	@echo "  make logs           follow service logs"
	@echo "  make migrate        apply all service migrations (DATABASE_URL_DIRECT when set)"
	@echo "  make migrate-status print each service migration version and dirty state"
	@echo "  make migrate-create SERVICE=parcel NAME=description  create a new migration pair"
	@echo "  make storage-up     start local S3-compatible storage (VersityGW)"
	@echo "  make db-audit       read-only source database inventory"
	@echo "  make db-backup      verified local PostgreSQL backup outside the repo"
	@echo "  make proof-transfer dry-run local proof files into object storage"
	@echo "  make proof-reconcile compare database proof keys with stored objects"
	@echo "  make prune-retention dry-run audit-log and webhook-attempt retention"
	@echo "  make prune-retention-apply delete rows past the approved windows"
	@echo "  make outbox-failed  report failed parcel outbox events"
	@echo "  make outbox-replay  return failed outbox events to PENDING (OUTBOX_ARGS=\"-older-than 720h\")"
	@echo "  make outbox-expire  delete old failed outbox events (OUTBOX_ARGS=\"-older-than 720h\")"
	@echo "  make db-verify      verify the documented database baseline (read-only)"
	@echo "  make seed           create the five deterministic demo users"
	@echo "  make seed-merchant  create and approve the deterministic merchant demo account"
	@echo "  make seed-parcels   create one demo parcel per canonical status"
	@echo "  make seed-demo      seed users, merchant, API key and parcels in Compose"
	@echo "  make merchant-api-pdf regenerate the merchant API guide HTML-to-PDF and public copy"
	@echo "  make migrate-down   roll back one migration per service (destructive)"
	@echo "  make check-routes   verify gateway routing against the running stack"
	@echo "  make project-name   print the resolved Compose project name"
	@echo "  make db-reset       delete local volumes and rebuild (destructive)"
	@echo "  make test           run every Go test with the race detector (no database needed)"
	@echo "  make test-db        run PostgreSQL integration tests against TEST_DATABASE_URL"
	@echo "  make test-access    run the cross-service access tests against the running stack"
	@echo "  make coverage       run the Go tests and print coverage per service and in total"
	@echo "  make coverage-merchant  enforce at least 60% merchant coverage with PostgreSQL tests"
	@echo "  make email-preview  render every email to tmp/email-preview/index.html"
	@echo "  make email-send-preview  send every email to Mailpit (http://localhost:8025)"
	@echo ""
	@echo "Kubernetes (k3d): run 'make help-k8s' (cluster, images, deploy, seed, test, cleanup)"

project-name:
	@config="$$($(COMPOSE) config 2>/dev/null)" || { \
		echo "error: '$(COMPOSE) config' failed; fix the Compose configuration or COMPOSE_PROJECT_NAME, then run '$(COMPOSE) config' to see the details." >&2; \
		exit 1; \
	}; \
	name="$$(printf '%s\n' "$$config" | awk '/^name:/{print $$2; exit}')"; \
	if [ -z "$$name" ]; then \
		echo "error: could not resolve the Compose project name from '$(COMPOSE) config'." >&2; \
		exit 1; \
	fi; \
	printf '%s\n' "$$name"

preflight:
	@if [ ! -f .env ] && { [ -z "$${POSTGRES_USER:-}" ] || [ -z "$${POSTGRES_DB:-}" ]; }; then \
		echo "error: .env is missing and POSTGRES_USER/POSTGRES_DB are not exported." >&2; \
		echo "       Run 'cp .env.example .env' and configure it, or export the required variables." >&2; \
		exit 1; \
	fi
	@$(COMPOSE) config --quiet
	@app_env="$$($(COMPOSE) config 2>/dev/null | awk '/^[[:space:]]+APP_ENV:/{sub(/^[[:space:]]*APP_ENV:[[:space:]]*/, ""); print; exit}')"; \
	app_env="$$(printf '%s' "$$app_env" | sed "s/^[[:space:]]*//;s/[[:space:]]*$$//;s/^[\"']//;s/[\"']$$//;s/^[[:space:]]*//;s/[[:space:]]*$$//")"; \
	app_env="$$(printf '%s' "$$app_env" | tr '[:upper:]' '[:lower:]')"; \
	case "$$app_env" in \
		development|staging|production) ;; \
		"") echo "error: APP_ENV is required. Set APP_ENV=development, staging, or production in .env or export it." >&2; exit 1 ;; \
		*) echo "error: APP_ENV must be one of: development, staging, production." >&2; exit 1 ;; \
	esac
	@jwt="$$($(COMPOSE) config 2>/dev/null | awk '/^[[:space:]]+JWT_ACCESS_SECRET:/{sub(/^[[:space:]]*JWT_ACCESS_SECRET:[[:space:]]*/, ""); print; exit}')"; \
	jwt="$$(printf '%s' "$$jwt" | sed "s/^[[:space:]]*//;s/[[:space:]]*$$//;s/^[\"']//;s/[\"']$$//;s/^[[:space:]]*//;s/[[:space:]]*$$//")"; \
	if [ -z "$$jwt" ]; then \
		echo "error: JWT_ACCESS_SECRET is required. Set it in .env or export it." >&2; \
		exit 1; \
	fi

require-images:
	@images="$$($(COMPOSE) config --images 2>/dev/null)"; \
	missing=0; \
	for service in $(BUILD_SERVICES); do \
		image="$$(printf '%s\n' "$$images" | grep -E "(^|/).*-$${service}$$" | head -n1)"; \
		if [ -z "$$image" ] || ! docker image inspect "$$image" >/dev/null 2>&1; then \
			echo "error: image for $$service is missing. Run 'make build' or 'make up-build'." >&2; \
			missing=1; \
		fi; \
	done; \
	test "$$missing" -eq 0

ensure-postgres:
	@$(COMPOSE) ps --status running --services 2>/dev/null | grep -qx postgres || { \
		echo "error: postgres is not running. Start it with 'docker compose up -d postgres' or run 'make up'." >&2; \
		exit 1; \
	}

bootstrap-db: ensure-postgres
	COMPOSE="$(COMPOSE)" ./scripts/bootstrap-db.sh

build: preflight
	@for service in $(BUILD_SERVICES); do \
		echo "Building $$service"; \
		$(COMPOSE) build $(BUILD_FLAGS) "$$service" || exit 1; \
	done

up: preflight require-images
	# Start only the dependencies first: readiness now requires the outbox relay
	# and worker consumers, which need the migrated schemas before they can
	# become healthy.
	$(COMPOSE) up -d --no-build --wait --wait-timeout 300 postgres rabbitmq mailpit
	$(MAKE) migrate
	$(COMPOSE) up -d --no-build --wait --wait-timeout 300
	$(MAKE) check-routes

up-build: preflight build
	$(MAKE) up

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=100

migrate:
	@if [ -n "$${DATABASE_URL_DIRECT:-}" ]; then \
		$(MAKE) migrate-remote ARGS=up; \
	else \
		$(MAKE) preflight; \
		./scripts/bootstrap-db.sh; \
		$(COMPOSE) run --rm --entrypoint /usr/local/bin/migrate-all migrate up; \
	fi

migrate-remote:
	@if [ "$(ARGS)" = "up" ]; then ./scripts/bootstrap-db.sh; fi
	$(MIGRATE_RUN) $(ARGS)

migrate-down:
	@if [ -n "$${DATABASE_URL_DIRECT:-}" ]; then \
		$(MAKE) migrate-remote ARGS=down; \
	else \
		$(MAKE) preflight; \
		$(COMPOSE) run --rm --entrypoint /usr/local/bin/migrate-all migrate down; \
	fi

migrate-status:
	@if [ -n "$${DATABASE_URL_DIRECT:-}" ]; then \
		$(MAKE) migrate-remote ARGS=status; \
	else \
		$(MAKE) preflight; \
		$(COMPOSE) run --rm --entrypoint /usr/local/bin/migrate-all migrate status; \
	fi

migrate-create:
	@test -n "$(SERVICE)" || { echo "error: SERVICE is required, for example SERVICE=parcel" >&2; exit 2; }
	@test -n "$(NAME)" || { echo "error: NAME is required, for example NAME=add_index" >&2; exit 2; }
	docker run --rm -v "$(CURDIR)/migrations:/migrations" \
		-v "$(CURDIR)/scripts/migrate.sh:/usr/local/bin/migrate-all:ro" \
		--entrypoint /usr/local/bin/migrate-all \
		-e MIGRATE_SERVICES="$(SERVICE)" \
		$(MIGRATE_IMAGE) create "$(SERVICE)" "$(NAME)"

storage-up:
	$(COMPOSE) --profile storage up -d --wait s3
	$(COMPOSE) --profile storage run --rm s3-init

storage-down:
	$(COMPOSE) --profile storage stop s3

db-audit:
	@if [ -n "$${DATABASE_URL_DIRECT:-}" ]; then \
		docker run --rm -i -e PGURL="$${DATABASE_URL_DIRECT}" postgres:16-alpine \
			sh -c 'psql "$$PGURL" -X -v ON_ERROR_STOP=1 -f -' \
			< scripts/audit-source-db.sql; \
	else \
		$(MAKE) ensure-postgres; \
		$(COMPOSE) exec -T postgres sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$$POSTGRES_USER" -d "$$POSTGRES_DB" -f -' \
			< scripts/audit-source-db.sql; \
	fi

db-backup: ensure-postgres
	BACKUP_SOURCE=compose ./scripts/backup-db.sh

db-backup-remote:
	BACKUP_SOURCE=url ./scripts/backup-db.sh

db-restore:
	@test -n "$${BACKUP:-}" || { echo "error: BACKUP=/path/to/dump is required" >&2; exit 2; }
	./scripts/restore-db.sh "$${BACKUP}"

db-rehearse-restore:
	@if [ -z "$${REHEARSAL_DATABASE_URL:-$${TEST_DATABASE_URL:-}}" ]; then \
		echo "error: REHEARSAL_DATABASE_URL (or TEST_DATABASE_URL) is required." >&2; \
		exit 2; \
	fi
	REHEARSAL_DATABASE_URL="$${REHEARSAL_DATABASE_URL:-$${TEST_DATABASE_URL}}" ./scripts/rehearse-restore.sh

proof-transfer:
	go run ./apps/services/parcel/proof-transfer

proof-transfer-apply:
	go run ./apps/services/parcel/proof-transfer -apply

proof-reconcile:
	go run ./apps/services/parcel/proof-transfer -reconcile

prune-retention:
	./scripts/prune-retention.sh

prune-retention-apply:
	APPLY=1 ./scripts/prune-retention.sh

outbox-failed:
	go run ./apps/services/parcel/outbox-tool

outbox-replay:
	go run ./apps/services/parcel/outbox-tool -replay -apply $(OUTBOX_ARGS)

outbox-expire:
	go run ./apps/services/parcel/outbox-tool -expire -apply $(OUTBOX_ARGS)

db-verify:
	@COMPOSE="$(COMPOSE)" ./scripts/verify-db.sh

seed:
	@if [ -z "$${DATABASE_URL:-}" ]; then \
		echo "error: DATABASE_URL is required. Export it or point it at a reachable disposable database." >&2; \
		exit 1; \
	fi
	go run ./apps/services/identity/seed

seed-merchant:
	@if [ -z "$${DATABASE_URL:-}" ]; then \
		echo "error: DATABASE_URL is required. Export it or point it at a reachable disposable database." >&2; \
		exit 1; \
	fi
	@if [ -z "$${SEED_MERCHANT_PASSWORD:-}" ]; then \
		echo "error: SEED_MERCHANT_PASSWORD is required for make seed-merchant (no default is provided)." >&2; \
		exit 1; \
	fi
	go run ./apps/services/merchant/seed

seed-parcels:
	@if [ -z "$${DATABASE_URL:-}" ]; then \
		echo "error: DATABASE_URL is required. Export it or point it at a reachable disposable database." >&2; \
		exit 1; \
	fi
	go run ./apps/services/parcel/seed

seed-demo:
	@COMPOSE="$(COMPOSE)" ./scripts/seed-demo.sh

db-reset:
	@if [ "$${CONFIRM_DB_RESET:-}" != "1" ]; then \
		echo "error: db-reset is destructive. Re-run with CONFIRM_DB_RESET=1 after confirming the target project." >&2; \
		echo "       Project: $$($(MAKE) -s project-name)" >&2; \
		exit 1; \
	fi
	@if [ "$${APP_ENV:-development}" = "production" ]; then \
		echo "error: refusing to reset volumes with APP_ENV=production." >&2; \
		exit 1; \
	fi
	@echo "WARNING: this deletes local PostgreSQL and RabbitMQ volumes."
	$(COMPOSE) down -v --remove-orphans
	$(COMPOSE) up -d postgres
	@echo "waiting for postgres to become healthy"
	@until [ "$$(docker inspect -f '{{.State.Health.Status}}' "$$($(COMPOSE) ps -q postgres)")" = "healthy" ]; do sleep 1; done
	$(MAKE) migrate

check-openapi:
	node --test "tests/contracts/*.test.mjs"

test:
	go test -race -count=1 ./...

test-access:
	@base="$$($(COMPOSE) port nginx 80 2>/dev/null | sed 's/.*://')"; \
	if [ -z "$$base" ]; then \
		echo "error: nginx is not running. Run 'make up' first (and 'make up-build' if your images are old)." >&2; \
		exit 1; \
	fi; \
	TEST_BASE_URL="http://localhost:$$base" go test -tags=access -count=1 -v ./tests/access/...

coverage:
	./scripts/coverage.sh

coverage-merchant:
	@if [ -z "$${TEST_DATABASE_URL:-}" ]; then \
		echo "error: TEST_DATABASE_URL is required for merchant coverage." >&2; \
		exit 1; \
	fi
	TEST_DATABASE_URL="$${TEST_DATABASE_URL}" go test -race -count=1 -tags=integration -covermode=atomic -coverprofile=merchant-coverage.out ./apps/services/merchant/...
	@go tool cover -func=merchant-coverage.out | tail -1
	@percent="$$(go tool cover -func=merchant-coverage.out | awk '/^total:/ {gsub(/%/,"",$$3); print $$3}')"; \
	 awk -v p="$$percent" 'BEGIN { if (p + 0 < 60) exit 1 }' || { \
		echo "error: merchant coverage $$percent% is below the required 60%." >&2; \
		exit 1; \
	 }

merchant-api-pdf:
	node scripts/merchant-api-pdf.mjs

email-preview:
	go run ./packages/go-common/emails/cmd/preview -out tmp/email-preview

email-send-preview:
	go run ./packages/go-common/emails/cmd/preview -out tmp/email-preview -send

test-storage:
	@if [ -z "$${STORAGE_TEST_ENDPOINT:-}" ]; then \
		echo "error: STORAGE_TEST_ENDPOINT is required for object storage integration tests." >&2; \
		echo "       Run 'make storage-up' and export the STORAGE_TEST_* variables." >&2; \
		exit 1; \
	fi
	STORAGE_TEST_ENDPOINT="$${STORAGE_TEST_ENDPOINT}" \
	STORAGE_TEST_ACCESS_KEY="$${STORAGE_TEST_ACCESS_KEY}" \
	STORAGE_TEST_SECRET_KEY="$${STORAGE_TEST_SECRET_KEY}" \
	STORAGE_TEST_BUCKET="$${STORAGE_TEST_BUCKET:-delivery-proofs-test}" \
	go test -race -count=1 -tags=integration,storage -v ./packages/go-common/objectstore

test-pooled:
	@if [ -z "$${TEST_POOLED_DATABASE_URL:-}" ]; then \
		echo "error: TEST_POOLED_DATABASE_URL is required for the PgBouncer compatibility test." >&2; \
		exit 1; \
	fi
	TEST_POOLED_DATABASE_URL="$${TEST_POOLED_DATABASE_URL}" \
	go test -race -count=1 -tags=integration -v ./packages/go-common/postgres -run TestPooledTransactionCompatibility

test-db:
	@if [ -z "$${TEST_DATABASE_URL:-}" ]; then \
		echo "error: TEST_DATABASE_URL is required for database integration tests." >&2; \
		echo "       The URL must allow CREATE DATABASE; tests create and drop isolated databases." >&2; \
		exit 1; \
	fi
	TEST_DATABASE_URL="$${TEST_DATABASE_URL}" go test -race -count=1 -tags=integration -v ./tests/integration/database/... ./apps/services/pricing/internal/http/... ./apps/services/notification-worker/internal/idempotency/... ./apps/services/notification-worker/internal/notificationlog/... ./apps/services/identity/internal/seed/... ./apps/services/merchant/internal/http/... ./apps/services/merchant/internal/repository/... ./apps/services/merchant/internal/seed/...
	@command -v migrate >/dev/null 2>&1 || { \
		echo "error: the golang-migrate 'migrate' CLI must be on PATH for parcel PostgreSQL tests." >&2; \
		exit 1; \
	}
	PARCEL_TEST_DATABASE_URL="$${PARCEL_TEST_DATABASE_URL:-$${TEST_DATABASE_URL}}" \
	TEST_DATABASE_URL="$${TEST_DATABASE_URL}" \
	go test -race -count=1 -v -tags=integration,postgres -run '^(TestParcel|TestCourier|TestRunCreatesSixStatusesAndIsIdempotent)' ./tests/integration ./tests/integration/parceltest ./apps/services/parcel/internal/repository ./apps/services/parcel/internal/http ./apps/services/parcel/internal/courier ./apps/services/parcel/internal/seed

check-routes:
	@base="$$($(COMPOSE) port nginx 80 2>/dev/null | sed 's/.*://')"; \
	if [ -z "$$base" ]; then \
		echo "error: nginx is not running. Run 'make up' or start the stack first." >&2; \
		exit 1; \
	fi; \
	BASE_URL="http://localhost:$$base" ./scripts/check-routes.sh

# ==========================================
# Kubernetes (k3d) local environment
# ==========================================
# The cluster, registry, images and release use the dedicated "swiftdrop"
# names. Scripts refuse to run against any other kubectl context.

K8S_CLUSTER ?= swiftdrop
K8S_NAMESPACE ?= swiftdrop
K8S_VALUES_VALIDATION ?= helm/environments/values-validation.yaml

.PHONY: k8s-prereq k8s-cluster-create k8s-images k8s-secrets k8s-deploy k8s-upgrade k8s-seed k8s-status k8s-validate k8s-dry-run k8s-test k8s-verify k8s-smoke k8s-smoke-workflow k8s-stability k8s-resources k8s-logs k8s-cluster-delete

help-k8s:
	@echo "  make k8s-prereq        check local Kubernetes tooling"
	@echo "  make k8s-cluster-create create/start the k3d cluster and registry"
	@echo "  make k8s-images        build and push application images"
	@echo "  make k8s-secrets       generate gitignored local secrets values from .env"
	@echo "  make k8s-deploy        install/upgrade the Helm release"
	@echo "  make k8s-upgrade       same as k8s-deploy (explicit upgrade path)"
	@echo "  make k8s-seed          seed demo users, merchant and parcels"
	@echo "  make k8s-validate      helm lint/template + schema/static validation"
	@echo "  make k8s-dry-run       server-side dry-run against the cluster"
	@echo "  make k8s-verify        automated acceptance checks"
	@echo "  make k8s-smoke         end-to-end API/workflow smoke tests"
	@echo "  make k8s-test          helm test + verify + smoke"
	@echo "  make k8s-stability     run traffic and assert no failures/restarts (STABILITY_SECONDS=900)"
	@echo "  make k8s-status        cluster and release status"
	@echo "  make k8s-cluster-delete delete the cluster (CONFIRM_DELETE=swiftdrop)"

k8s-prereq:
	@missing=0; for cmd in docker k3d kubectl helm go node pnpm; do \
		if ! command -v $$cmd >/dev/null 2>&1; then \
			echo "missing: $$cmd" >&2; missing=1; \
		fi; \
	done; \
	if [ "$$missing" -ne 0 ]; then echo "Install the missing tools, then retry." >&2; exit 1; fi; \
	docker info >/dev/null 2>&1 || { echo "Docker is not running." >&2; exit 1; }; \
	k3d version; helm version --short; kubectl version --client=true --output=yaml 2>/dev/null | sed -n 's/gitVersion: //p' | head -1; \
	echo "prerequisites OK"

k8s-cluster-create:
	./scripts/k8s/cluster-create.sh

k8s-images:
	./scripts/k8s/images.sh all

k8s-secrets:
	./scripts/k8s/secrets.sh

k8s-deploy:
	./scripts/k8s/deploy.sh

k8s-upgrade: k8s-deploy

k8s-seed:
	./scripts/k8s/seed.sh

k8s-status:
	./scripts/k8s/status.sh

k8s-validate:
	./scripts/k8s/check-gateway-parity.sh
	helm dependency build helm/swiftdrop >/dev/null
	helm lint helm/swiftdrop -f helm/environments/values-local.yaml -f $(K8S_VALUES_VALIDATION)
	helm lint helm/swiftdrop -f helm/environments/values-gke.yaml
	helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-local.yaml -f $(K8S_VALUES_VALIDATION) >/dev/null
	helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-gke.yaml >/dev/null
	@if command -v kubeconform >/dev/null 2>&1; then \
		echo "validating rendered manifests with kubeconform"; \
		helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-local.yaml -f $(K8S_VALUES_VALIDATION) | kubeconform -strict -summary -kubernetes-version 1.35.0; \
		helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-gke.yaml | kubeconform -strict -summary -kubernetes-version 1.35.0; \
	else \
		echo "kubeconform not installed; skipping schema validation (brew install kubeconform)"; \
	fi

k8s-dry-run: k8s-validate
	@kubectl create namespace swiftdrop-dryrun --dry-run=client -o yaml | kubectl apply -f - >/dev/null
	@helm template swiftdrop helm/swiftdrop -n swiftdrop-dryrun -f helm/environments/values-local.yaml -f $(K8S_VALUES_VALIDATION) | kubectl apply --dry-run=server -n swiftdrop-dryrun -f - >/dev/null
	@kubectl delete namespace swiftdrop-dryrun --wait=false >/dev/null
	@echo "server-side dry-run passed"

k8s-verify:
	./scripts/k8s/verify.sh

k8s-smoke:
	./scripts/k8s/smoke.sh

k8s-test: k8s-verify k8s-smoke k8s-smoke-workflow
	helm test swiftdrop -n $(K8S_NAMESPACE) --logs

k8s-smoke-workflow:
	./scripts/k8s/smoke-workflow.sh

k8s-stability:
	STABILITY_SECONDS=$(or $(STABILITY_SECONDS),900) ./scripts/k8s/stability.sh

k8s-resources:
	./scripts/k8s/resources.sh

k8s-logs:
	kubectl -n $(K8S_NAMESPACE) logs -l app.kubernetes.io/part-of=swiftdrop --all-containers --prefix --tail=100

k8s-cluster-delete:
	./scripts/k8s/cluster-delete.sh

# ==========================================
# GKE development environment
# ==========================================
# Provisioning is scoped to the approved project/cluster in scripts/gke/lib.sh.
# Cloud mutations require the explicit authorization recorded in
# docs/gke-migration/authorization-record.md.

.PHONY: tofu-plan-gcp tofu-plan-neon help-gke gke-preflight gke-plan gke-apis gke-provision gke-network gke-identity gke-cluster gke-secrets gke-bootstrap gke-build gke-images gke-migrate gke-deploy gke-upgrade gke-status gke-logs gke-validate gke-test gke-stability gke-audit gke-cost gke-cleanup-plan gke-cleanup gke-teardown-audit

help-gke:
	@echo "  make gke-preflight   read-only gcloud/project/cluster checks"
	@echo "  make gke-plan        print the approved architecture, resources and cost envelope"
	@echo "  make gke-apis        enable the approved Google Cloud APIs"
	@echo "  make gke-provision   APIs, network, identities, registry, cluster and Secret Manager"
	@echo "  make gke-bootstrap   install/verify namespace, Istio ambient, ESO and Argo CD"
	@echo "  make gke-build       build and push linux/amd64 images"
	@echo "  make gke-migrate     run in-cluster migrations (pre-sync)"
	@echo "  make gke-deploy      build, migrate, commit the immutable tag and wait for Argo CD"
	@echo "  make gke-upgrade     alias for gke-deploy"
	@echo "  make gke-status      cluster, Argo CD, workloads, services"
	@echo "  make gke-validate    render + lint the GKE overlay and run kubeconform"
	@echo "  make gke-test        private-access functional verification"
	@echo "  make gke-stability   15-minute GKE stability observation"
	@echo "  make gke-audit       inventory resources and flag leftovers"
	@echo "  make gke-cost        inventory + cost estimate"
	@echo "  make gke-cleanup-plan print teardown boundaries"
	@echo "  make gke-cleanup     destroy approved resources (CONFIRM_DELETE=swiftdrop-gke)"
	@echo "  make gke-teardown-audit audited inventory/destroy -> GCS audit bucket"

tofu-plan-gcp:
	cd infra/tofu/gcp && tofu init -input=false && tofu plan

tofu-plan-neon:
	set -a; . ./.env; set +a; cd infra/tofu/neon && tofu init -input=false && tofu plan

gke-preflight:
	./scripts/gke/preflight.sh

gke-plan:
	@echo "Project: sharp-maker-516018-j7 (billing account 012FFB-8BE5B9-C5B19E)"
	@echo "Region/zone: us-central1 / us-central1-a"
	@echo "Cluster: swiftdrop-gke, GKE Standard zonal, Stable channel, 1 x e2-standard-2 (2 vCPU/8 GiB), 50 GB pd-balanced"
	@echo "Network: swiftdrop-vpc 10.10.0.0/20 (pods 10.20.0.0/14, services 10.24.0.0/20), public node, no NAT/LB"
	@echo "Data: in-cluster PostgreSQL, RabbitMQ, Mailpit; proof PVC; no Cloud SQL/managed broker"
	@echo "Platform: Istio ambient mTLS, Secret Manager + External Secrets, Argo CD"
	@echo "Access: private kubectl port-forward only; no domain/TLS/public load balancer"
	@echo "Cost: ~\$58/month in us-central1 (node ~\$49, disks ~\$5.5, AR/IP/logging ~\$5);"
	@echo "      GKE control-plane fee ~\$73/month is offset by the \$74.40 free-tier credit."
	@echo "Budget: \$100/month with alerts every \$10."

gke-apis:
	./scripts/gke/enable-apis.sh

gke-network:
	./scripts/gke/provision-network.sh

gke-identity:
	./scripts/gke/provision-identity.sh

gke-cluster:
	./scripts/gke/provision-cluster.sh

gke-secrets:
	./scripts/gke/secrets.sh

gke-provision: gke-apis gke-network gke-identity gke-cluster gke-secrets
	@echo "provisioning complete"

gke-bootstrap:
	./scripts/gke/bootstrap-addons.sh

gke-build:
	./scripts/gke/build-images.sh

gke-images: gke-build

gke-migrate:
	./scripts/gke/migrate.sh

gke-deploy:
	./scripts/gke/release.sh

gke-upgrade: gke-deploy

gke-status:
	@echo "== gcloud =="; gcloud config get-value project; gcloud container clusters list --filter="name=swiftdrop-gke" --format='table(name,location,status,currentMasterVersion,currentNodeCount)'
	@echo "== Argo CD =="; kubectl -n argocd get application swiftdrop -o jsonpath='{.status.sync.status}{" "}{.status.health.status}{"\n"}'
	@echo "== workloads =="; kubectl -n swiftdrop get deploy,sts,jobs,pods,pvc,svc --no-headers | head -40
	@echo "== nodes =="; kubectl get nodes -o wide

gke-logs:
	kubectl -n swiftdrop logs -l app.kubernetes.io/part-of=swiftdrop --all-containers --prefix --tail=100

gke-validate:
	helm dependency build helm/swiftdrop >/dev/null
	helm lint helm/swiftdrop -f helm/environments/values-gke-dev.yaml
	helm lint helm/swiftdrop -f helm/environments/values-gke.yaml
	helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-gke-dev.yaml >/dev/null
	helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-gke.yaml >/dev/null
	@if command -v kubeconform >/dev/null 2>&1; then \
		helm template swiftdrop helm/swiftdrop -n swiftdrop -f helm/environments/values-gke-dev.yaml | kubeconform -strict -skip ExternalSecret,Gateway,HTTPRoute,Rollout,AnalysisTemplate -summary -kubernetes-version 1.35.0; \
	else echo "kubeconform not installed"; fi

gke-test:
	./scripts/gke/verify.sh

gke-stability:
	./scripts/gke/stability.sh

gke-audit:
	./scripts/gke/audit.sh

gke-cost:
	@echo "Estimated monthly (us-central1, USD, on-demand, list prices):"
	@echo "  e2-standard-2 node           48.92"
	@echo "  50 GB pd-balanced boot disk   ~5.00"
	@echo "  4 GB PVCs                     ~0.40"
	@echo "  Artifact Registry (~1 GB)     ~0.10"
	@echo "  node external IP              ~3.65"
	@echo "  egress/logging/secret         ~1-2"
	@echo "  GKE control plane             73.00 (offset by 74.40 credit for one zonal cluster)"
	@echo "  Approx total                 ~58-60/month"
	@echo "  Worst case without credit    ~131-133/month"
	./scripts/gke/audit.sh

gke-cleanup-plan:
	@echo "This teardown deletes: Argo CD Application, namespace swiftdrop and its PVC/PDs, GKE cluster swiftdrop-gke,"
	@echo "node boot disk, leftover pvc-* disks, node/ESO service accounts, optional Secret Manager secret/AR repo,"
	@echo "firewall rules for swiftdrop-vpc, subnet swiftdrop-us-central1 and VPC swiftdrop-vpc."
	@echo "It keeps: the billing budget, and by default the Secret Manager secret and Artifact Registry images."
	@echo "Run: CONFIRM_DELETE=swiftdrop-gke [DELETE_SECRET=1] [DELETE_IMAGES=1] make gke-cleanup"

gke-cleanup:
	./scripts/gke/teardown.sh

gke-teardown-audit:
	./scripts/gke/teardown-audit.sh
