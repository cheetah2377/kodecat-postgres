# Kodemeio PostgreSQL 16 - Central Database
COMPOSE = docker compose -f docker-compose.prod.yml --env-file .env.prod
CONTAINER = $$(docker ps --filter "name=postgres-16" --filter "ancestor=kodemeio-postgres" --format "{{.Names}}" | head -1)

.PHONY: help up down restart logs ps health validate backup test lint

up:
	$(COMPOSE) up -d

down:
	$(COMPOSE) down

restart:
	$(COMPOSE) restart

logs:
	$(COMPOSE) logs -f

logs-pg:
	$(COMPOSE) logs -f postgres

logs-pgbouncer:
	$(COMPOSE) logs -f pgbouncer

ps:
	$(COMPOSE) ps

health:
	@$(COMPOSE) exec postgres /scripts/health.sh 2>/dev/null || $(COMPOSE) ps --format "table {{.Name}}\t{{.Status}}"

dashboard:
	@$(COMPOSE) exec postgres /scripts/dashboard.sh 2>/dev/null || echo "Run inside container: /scripts/dashboard.sh"

validate:
	$(COMPOSE) config --quiet && echo "Compose file is valid"
	@if [ -f docker-compose.replica.yml ]; then \
		docker compose -f docker-compose.replica.yml --env-file .env.prod.replica config --quiet && echo "Replica compose is valid"; \
	fi

backup:
	@$(COMPOSE) exec postgres /scripts/backup.sh 2>/dev/null || echo "Run inside container: /scripts/backup.sh"

backup-s3:
	@$(COMPOSE) exec postgres /scripts/s3.sh backup 2>/dev/null || echo "Run: /scripts/s3.sh backup"

restore-s3:
	@$(COMPOSE) exec postgres /scripts/s3.sh restore $(BACKUP) 2>/dev/null || echo "Usage: make restore-s3 BACKUP=filename"

connections:
	@$(COMPOSE) exec postgres /scripts/connections.sh 2>/dev/null

slow-queries:
	@$(COMPOSE) exec postgres /scripts/slow-queries.sh 2>/dev/null

test:
	@echo "Running validation..."
	@$(COMPOSE) config --quiet && echo "Compose: OK"
	@for s in scripts/*.sh docker/*.sh initdb/*.sh; do \
		if [ -f "$$s" ]; then bash -n "$$s" && echo "$$s: OK"; fi; \
	done

lint:
	@ERRORS=0; for s in scripts/*.sh docker/*.sh initdb/*.sh; do \
		if [ -f "$$s" ]; then bash -n "$$s" || ERRORS=1; fi; \
	done; \
	if [ "$$ERRORS" -eq 0 ]; then echo "All scripts: syntax OK"; fi

help:
	@echo "Kodemeio PostgreSQL 16 - Central Database"
	@echo ""
	@echo "Lifecycle:"
	@echo "  make up              Start services"
	@echo "  make down            Stop services"
	@echo "  make restart         Restart services"
	@echo "  make logs            Follow logs"
	@echo "  make logs-pg         Follow PostgreSQL logs"
	@echo "  make logs-pgbouncer  Follow PgBouncer logs"
	@echo "  make ps              Show services"
	@echo ""
	@echo "Monitoring:"
	@echo "  make health          Check health"
	@echo "  make dashboard       Show database dashboard"
	@echo "  make connections     Show active connections"
	@echo "  make slow-queries    Show slow queries"
	@echo ""
	@echo "Backup:"
	@echo "  make backup          Create local backup"
	@echo "  make backup-s3       Backup to S3"
	@echo "  make restore-s3 BACKUP=file  Restore from S3"
	@echo ""
	@echo "Quality:"
	@echo "  make validate        Validate config"
	@echo "  make test            Run tests"
	@echo "  make lint            Lint scripts"
