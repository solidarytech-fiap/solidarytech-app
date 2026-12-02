# Guia de deploy - do zero ao ambiente completo

Tempo total estimado: ~60 min (a maior parte é espera do EKS e do RDS).

## Antes de tudo: o perfil AWS certo

Esta máquina tem vários perfis AWS, e o `[default]` aponta para uma conta corporativa. Todos os comandos locais deste guia precisam usar o perfil do Academy. Rode em **todo terminal novo**:
```bash
export AWS_PROFILE=aws_fiap
aws sts get-caller-identity --query '[Account,Arn]' --output text
```
A saída precisa mostrar um Arn com **`assumed-role/voclabs/`**. Se mostrar outro Arn, ou o erro `ExpiredToken`, **pare** e atualize o perfil `[aws_fiap]` em `~/.aws/credentials` (passo 1). O número da conta pode mudar a cada laboratório — o `voclabs` é o que identifica o Academy.

Como proteção extra, o Terraform e o workflow Preflight têm uma verificação: recusam rodar se o Arn não contém `voclabs`. Então, mesmo se você errar o `export`, nada é aplicado em outra conta.

## 0. Uma vez só (persiste entre sessões)

### 0.1 Token do gh com escopo para workflows e secrets da org
```bash
gh auth refresh -h github.com -s workflow,admin:org
```

### 0.2 Bucket do Terraform state
```bash
export AWS_PROFILE=aws_fiap            # ver "Antes de tudo"
cd terraform/bootstrap
terraform init
terraform plan                         # deve listar 4 recursos a criar (bucket, versionamento, criptografia, bloqueio público)
terraform apply
terraform output -raw state_bucket     # usado no passo 0.4
```
O state do bootstrap é local (`terraform.tfstate`, no .gitignore). Guarde-o e não apague. Se o bucket já existir de uma sessão anterior, o `plan` mostra "No changes": é só seguir.

### 0.3 PAT para GitOps (CI -> repo deploy)
GitHub > Settings > Developer settings > Fine-grained token:
- Resource owner: `solidarytech-fiap`. Repositório: `solidarytech-deploy`.
- Permissões: **Contents: Read and write**, **Actions: Read and write**.

### 0.4 Secrets da organização (valem para os 2 repos)
> Os repos devem ser **públicos**. Assim o ArgoCD lê o `solidarytech-deploy` sem credencial e o plano Free da org libera os org secrets. Se forem privados, use `gh secret set ... -R solidarytech-fiap/<repo>` em cada repo e cadastre o repo no ArgoCD com um token.

```bash
ORG=solidarytech-fiap
gh secret set TF_STATE_BUCKET --org $ORG --visibility all --body "$(terraform -chdir=terraform/bootstrap output -raw state_bucket)"
gh secret set GITOPS_TOKEN    --org $ORG --visibility all     # cole o PAT do passo 0.3 quando pedir (não fica no histórico do shell)
gh secret set BUDGET_EMAILS   --org $ORG --visibility all --body '["seu-email@exemplo.com"]'
gh secret list --org $ORG                                      # confere os 3 nomes
```
O `BUDGET_EMAILS` precisa estar no formato de lista, com colchetes e aspas duplas, porque vira uma variável `list(string)` do Terraform.

## 1. Início de cada sessão do AWS Academy

As credenciais expiram a cada sessão (cerca de 4 h).

1. No Learner Lab, abra **AWS Details > AWS CLI > Show** e copie as 3 linhas de chave.
2. Em `~/.aws/credentials`, substitua as 3 linhas **abaixo de `[aws_fiap]`**. O bloco copiado vem com o cabeçalho `[default]`: não cole esse cabeçalho, senão as credenciais vão para o perfil errado.
3. Rode o script, que valida a credencial, atualiza os 3 secrets `AWS_*` na org e dispara o Preflight:
```bash
./scripts/local/sync-session.sh
```
Ele termina em ~30 s, e a última linha é o resultado do Preflight. Se ele falhar, pare e corrija.

## 2. Infraestrutura (Terraform)
Actions > **Terraform Apply (infra completa)** > `action=apply`, `trigger_argocd=true`.

Ordem executada: networking, security, data | platform | compute, finops (pode falhar no Academy sem bloquear), relatório de tags, disparo do ArgoCD.

Ao final, o ArgoCD já sobe, mas os 3 serviços ficam em `ImagePullBackOff`: o ECR acabou de ser criado e está vazio. Isso é esperado e se resolve no passo 3.

## 3. Imagens (CI/CD) - em toda sessão
O destroy do fim da sessão apaga o ECR junto com as imagens, e em toda sessão o primeiro build precisa acontecer. O workflow `Install ArgoCD` já dispara os 3 pipelines para você, então **não há nada manual aqui**. Acompanhe:
```bash
gh run list -R solidarytech-fiap/solidarytech-app --limit 3    # os 3 ficam verdes em ~6 min
```
Cada pipeline roda testes, lint, SAST, SCA, build, Trivy, push no ECR e commit da nova tag no `solidarytech-deploy`. O ArgoCD faz o deploy.

Pode rodar o pipeline de novo sem commit novo. Se a imagem daquele commit já estiver no ECR, o push é pulado (o repositório é imutável).

## 4. ArgoCD e plataforma
O workflow **Install ArgoCD + App-of-Apps** (`solidarytech-deploy`) é disparado pelo passo 2. O resumo dele mostra as URLs.
```bash
export AWS_PROFILE=aws_fiap
aws eks update-kubeconfig --name solidarytech-eks --region us-east-1
kubectl get applications -n argocd
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```

## 5. Validação
```bash
ING=$(kubectl get svc ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
BASE_URL=http://$ING ./scripts/local/smoke-test.sh
BASE_URL=http://$ING DURATION=600 RPS=5 ./scripts/load-test.sh   # popula os dashboards
kubectl -n observability port-forward svc/kube-prometheus-stack-grafana 3000:80
aws ssm get-parameter --name /solidarytech/prod/observability/grafana-admin --with-decryption --query Parameter.Value --output text
```

## 6. Datadog (semana 7, trial de 14 dias)
1. Criar a conta trial. Gerar a API key e a Application key.
2. Guardar no SSM (fora do Terraform, porque persistem entre destroys). O `read -s` pede o valor sem exibir e sem gravar no histórico do shell:
```bash
export AWS_PROFILE=aws_fiap
read -rsp "Datadog API key: " V && aws ssm put-parameter --name /solidarytech/prod/datadog/api-key --type SecureString --value "$V" --overwrite; echo
read -rsp "Datadog Application key: " V && aws ssm put-parameter --name /solidarytech/prod/datadog/app-key --type SecureString --value "$V" --overwrite; echo
read -rsp "GitHub PAT (Actions: write no solidarytech-deploy): " V && aws ssm put-parameter --name /solidarytech/prod/github/webhook-pat --type SecureString --value "$V" --overwrite; echo
unset V
aws ssm put-parameter --name /solidarytech/prod/datadog/site --type String --value 'datadoghq.com' --overwrite
```
3. Ativar o exporter Datadog no Collector (GitOps):
```bash
cd ../solidarytech-deploy
git mv -f k8s/apps-optional/otel-collector-datadog.yaml k8s/apps/12-otel-collector.yaml
git mv k8s/apps-optional/14-datadog-secret.yaml k8s/apps/
git commit -m "feat(observability): ativa Datadog APM" && git push
```
4. Configurar JSM e Slack (`docs/itsm.md`, seção 7) e rodar **Datadog Terraform** com `apply`.
5. Confirmar o nome das métricas `trace.*` em Metrics Explorer e ajustar `trace_operation` se necessário.

## 7. Demonstrações
| Demo | Como |
|---|---|
| SLO / alerta / self-healing | `./scripts/local/chaos.sh on 0.3 0` (descobre Ingress e token sozinho) |
| DR (Velero) | `solidarytech-deploy` > Actions > **DR Drill** > `confirm=drill` |
| Rightsizing | `./scripts/rightsizing-report.sh`, commit no overlay, ArgoCD |
| Tags | resumo do Terraform Apply e `./scripts/check-tags.sh` |

## 8. Fim da sessão (economia de créditos)
Actions > **Terraform Destroy** > `confirm=destroy`. Ele remove os Load Balancers do cluster antes de destruir a VPC.

O que persiste: bucket de state, SSM `/datadog/*` e `/github/*`, repos e secrets do GitHub.
