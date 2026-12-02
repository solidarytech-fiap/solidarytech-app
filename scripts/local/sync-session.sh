#!/usr/bin/env bash
# Rode no inicio de toda sessao do AWS Academy (apos atualizar ~/.aws/credentials).
# Em ~30s, o script:
#   1. valida que a credencial do perfil aws_fiap e do Academy;
#   2. copia AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_SESSION_TOKEN para
#      os secrets da org solidarytech-fiap (os dois repos herdam);
#   3. dispara o Preflight Check e aguarda o resultado.
# Com as 3 credenciais em dia, o deploy completo e: rodar Terraform Apply.

set -euo pipefail

PROFILE="${AWS_PROFILE:-aws_fiap}"
ORG="${ORG:-solidarytech-fiap}"

# 1. valida o perfil
ARN=$(aws sts get-caller-identity --profile "$PROFILE" --query Arn --output text)
ACC=$(aws sts get-caller-identity --profile "$PROFILE" --query Account --output text)
echo "conta: $ACC"
echo "arn:   $ARN"
if ! grep -q "assumed-role/voclabs/" <<<"$ARN"; then
  echo "ERRO: perfil $PROFILE nao e do AWS Academy. Edite ~/.aws/credentials [$PROFILE]."
  exit 1
fi

# 2. espelha as credenciais nos org secrets (todas as 3 em uma passada)
echo "atualizando secrets AWS_* na org $ORG..."
for k in aws_access_key_id aws_secret_access_key aws_session_token; do
  v=$(aws configure get "$k" --profile "$PROFILE")
  if [[ -z $v ]]; then echo "ERRO: $k vazio no perfil $PROFILE"; exit 1; fi
  name=$(tr '[:lower:]' '[:upper:]' <<<"$k")
  gh secret set "$name" --org "$ORG" --visibility all --body "$v"
done

# 3. dispara o Preflight Check e aguarda (nao bloqueia o terminal se der timeout)
echo "disparando Preflight Check..."
gh workflow run preflight-check.yml -R "$ORG/solidarytech-app"
sleep 5
RUN=$(gh run list -R "$ORG/solidarytech-app" --workflow preflight-check.yml --limit 1 --json databaseId -q '.[0].databaseId')
echo "acompanhe: https://github.com/$ORG/solidarytech-app/actions/runs/$RUN"
gh run watch "$RUN" -R "$ORG/solidarytech-app" --exit-status || {
  echo "ERRO: Preflight falhou. Veja o log acima e corrija antes de rodar Terraform Apply."
  exit 1
}
echo "pronto. Proximo passo: Actions > Terraform Apply > Run."
