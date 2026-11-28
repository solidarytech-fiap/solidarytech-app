#!/usr/bin/env bash
# Sobe o ambiente local completo: servicos + LocalStack + observabilidade.
# Sincroniza antes as regras de SLO e os dashboards do repo solidarytech-deploy.
set -euo pipefail
cd "$(dirname "$0")/../.."

python3 scripts/local/sync-observability.py
docker compose up -d --build "$@"

cat <<'EOF'

Ambiente local:
  Gateway (imita o Ingress) http://localhost:8080   ex.: /donation/donations
  Grafana                   http://localhost:3000   (admin / admin)
  Prometheus                http://localhost:9090   (Alerts: regras de SLO)
  Jaeger (traces)           http://localhost:16686

Testes:
  BASE_URL=http://localhost:8080 ./scripts/local/smoke-test.sh
  BASE_URL=http://localhost:8080 DURATION=600 RPS=5 ./scripts/load-test.sh
  BASE_URL=http://localhost:8080 CHAOS_TOKEN=local-chaos ./scripts/chaos.sh on 0.3 0
EOF
