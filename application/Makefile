.PHONY: up down logs test

# Build and start everything on http://localhost:8080
up:
	docker compose up -d --build

# Stop and delete all data (the next `make up` seeds again)
down:
	docker compose down -v --remove-orphans

logs:
	docker compose logs -f --tail=100

# API tests against the running PostgreSQL and Redis (uses a separate orderly_test database)
test:
	docker compose exec -T db psql -U orderly -c "CREATE DATABASE orderly_test" 2>/dev/null || true
	docker compose run --rm --no-deps -v $(CURDIR)/backend:/app \
	  -e DATABASE_URL="postgresql://orderly:orderly@db:5432/orderly_test?sslmode=disable" \
	  -e REDIS_URL=redis://redis:6379/5 -e STORAGE=local \
	  api-a sh -c "pip install -q --user -r requirements-dev.txt && python -m pytest -q"
