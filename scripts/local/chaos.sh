#!/usr/bin/env bash
# Chaos cli completo: le o token do SSM, descobre o Ingress e envia o POST.
# Nao exige BASE_URL/CHAOS_TOKEN manuais; use so:
#   ./scripts/local/chaos.sh on 0.3 0   (30% de erros)
#   ./scripts/local/chaos.sh off
# O modo local (sem AWS) continua: BASE_URL=http://localhost:8080 ./scripts/chaos.sh ...

set -euo pipefail

mode="${1:-on}"
rate="${2:-0.3}"
lat="${3:-0}"

export AWS_PROFILE="${AWS_PROFILE:-aws_fiap}"
export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"

# 1. descobre o Ingress do cluster
aws eks update-kubeconfig --name solidarytech-eks --region "$AWS_REGION" >/dev/null
ING=$(kubectl get svc ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
BASE_URL="http://$ING"

# 2. token do SSM
TOKEN=$(aws ssm get-parameter --name /solidarytech/prod/donation/chaos-token \
  --with-decryption --query Parameter.Value --output text)

case "$mode" in
  on)  body="{\"error_rate\":$rate,\"latency_ms\":$lat}" ;;
  off) body='{"error_rate":0,"latency_ms":0}' ;;
  *)   echo "uso: $0 on <rate> <latency_ms> | off"; exit 1 ;;
esac

# 3. varios POSTs (cada um atinge 1 pod; com HPA = varias replicas)
echo "aplicando chaos em $ING/donation (varias replicas)..."
for _ in $(seq 10); do
  curl -sfS -H "X-Chaos-Token: $TOKEN" -H 'Content-Type: application/json' \
    -d "$body" "$BASE_URL/donation/admin/chaos" | jq -c .
done
