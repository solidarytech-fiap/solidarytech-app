# Memórias do projeto SolidaryTech (passagem de bastão)

Resumo de tudo o que foi feito até 03/12/2026, para quem assumir o projeto. Os detalhes estão nos documentos citados em cada seção.

## 1. O que é

Entrega do **Hackathon da Fase 5** da PosTech DevOps (FIAP). Vale 90% da nota das disciplinas da fase. O enunciado pede para construir, operar, monitorar, otimizar custos e dar resiliência a 3 microsserviços da SolidaryTech, cobrindo:

- **Fundação (fases 1 a 4):** Docker, Kubernetes, Terraform, CI/CD com DevSecOps, GitOps com ArgoCD, observabilidade e APM.
- **Fase 5:** SRE (SLI/SLO/SLA, error budget, MTTR), FinOps (tags, rightsizing, forecast), ITSM/AIOps (Watchdog, ciclo de incidente) e DR (PCN com RTO/RPO, Velero).
- **Entregáveis:** repositório, vídeo de até 20 min (pitch executivo e demo) e relatório PDF com evidências.

Regra de avaliação do PDF: o que não aparecer funcionando no vídeo ou no relatório perde pontos.

## 2. Onde está cada coisa

| Item | Local |
|---|---|
| Código, Terraform, CI e docs | https://github.com/solidarytech-fiap/solidarytech-app |
| GitOps (manifests, ArgoCD, observabilidade, Datadog) | https://github.com/solidarytech-fiap/solidarytech-deploy |
| Código original do professor | `hackathon-DCLT` (fork em `auerhahn1/hackathon-DCLT`). **Não alterar.** Os serviços foram copiados para `solidarytech-app/src/`. |
| Projeto anterior usado como referência | `~/FIAP/tech-tm` (org `tech-tm`, projeto togglemaster) |
| Estado atual e números medidos | `STATUS.md` |
| Passo a passo de deploy | `docs/DEPLOY.md` |
| Documentos para o relatório | `docs/arquitetura.md`, `sre.md`, `finops.md`, `pcn.md`, `itsm.md`, `runbooks/`, `postmortem-template.md` |
| Roteiro do vídeo e esqueleto do relatório | `docs/roteiro-video.md`, `docs/relatorio.md` |

A organização `solidarytech-fiap` está no plano Free, e os dois repos são **públicos**. Isso é necessário: o ArgoCD lê o repo deploy sem credencial, e os secrets da organização só funcionam assim no plano Free.

## 3. Decisões tomadas

| Tema | Decisão | Motivo |
|---|---|---|
| Nuvem | AWS (EKS em us-east-1, DR em us-west-2), conta do AWS Academy | o código usa SQS e DynamoDB |
| APM | Datadog, ativado só na semana 7 | o trial dura 14 dias e precisa cobrir a gravação |
| Observabilidade até lá | Prometheus, Grafana, Loki, OpenTelemetry e Jaeger (só no ambiente local) | exigidos pelo PDF e gratuitos |
| DR | Opção A do PDF (Velero para S3 em us-west-2), mais `pg_dump` a cada 15 min para us-west-2 e replicação do ECR | menor custo; o `pg_dump` garante o RPO dos dados de doação |
| Repos | 2 repos (app e deploy) | padrão GitOps, igual ao togglemaster |
| Segredos | SSM Parameter Store + External Secrets Operator | o Secrets Manager é bloqueado no Academy |
| Credencial dos pods | LabRole do node via IMDSv2 (hop limit 2) | o Academy não permite criar IAM Roles, então não há IRSA. Nenhuma chave fica em pod. |
| Custo | sem NAT Gateway, DynamoDB on-demand, RDS single-AZ, destroy ao fim de cada sessão | créditos limitados |

## 4. O que foi construído

**Serviços** (`src/`), a partir do código do professor:
- Corrigido o que não compilava: `go.mod` inválido e imports sem uso. O pgx v4 (descontinuado, com CVE sem correção) foi migrado para o v5, e as dependências Python foram atualizadas para versões sem CVE.
- Os 3 serviços ganharam `/metrics` (Golden Metrics com os mesmos nomes nos 3), `/ready`, logs JSON com `trace_id`, tracing OTel com spans de PostgreSQL, SQS e DynamoDB, e graceful shutdown.
- O donation-service ganhou validação de payload, retry no SQS e o endpoint `/admin/chaos`, que injeta erros e latência para as demos e é protegido por token do SSM.
- O volunteer-service passou a consultar pelo índice `ngo_id-index` em vez de `Scan`.
- Testes: 6 em Go e 8 em Python. Dockerfiles multi-stage, não-root e com sistema de arquivos só leitura. Imagens: Go com 31 MB, Python com 179 e 196 MB.

**Terraform** (`terraform/`):
- `bootstrap`: bucket de state, rodado uma vez na máquina local.
- 6 camadas: `networking`, `security`, `data`, `platform`, `compute` e `finops` (Budget).
- Módulos próprios:
  - `academy-guard`: recusa rodar se a credencial não for do Academy.
  - `s3-bucket`: contorna uma política do Academy, ver a seção 9.
- Tags obrigatórias por `default_tags` em todas as camadas, mais o propagado para EC2, Load Balancers, log group do EKS e ECR replicado.

**CI/CD** (`.github/workflows` do repo app):
- Um pipeline por serviço: testes, lint, SAST (gosec, bandit), SCA (govulncheck, pip-audit, Trivy), build, Trivy da imagem bloqueando CRITICAL, push no ECR e commit da nova tag no repo deploy.
- Terraform CI: fmt, validate, tflint (com política de tags) e Checkov.
- Workflows de Terraform Apply e Destroy, e o Preflight.

**GitOps** (repo deploy):
- App-of-Apps com 12 Applications, em ordem de subida:

  | Application | Entrega |
  |---|---|
  | `root` | as outras 11 (é a única aplicada pelo workflow) |
  | `external-secrets`, `platform-config` | operador External Secrets e o `ClusterSecretStore` do SSM |
  | `ingress-nginx` | Ingress e Load Balancer público |
  | `metrics-server` | métricas para o HPA |
  | `kube-prometheus-stack` | Prometheus, Grafana e Alertmanager |
  | `loki-stack` | Loki e Promtail |
  | `otel-collector` | coletor de traces |
  | `observability-config` | dashboards, regras de SLO e alertas |
  | `velero`, `velero-config` | Velero e os Schedules de backup |
  | `solidarytech` | os 3 serviços, Ingress, segredos, jobs de schema e CronJobs de `pg_dump` |
- Dashboards (Golden Signals, SLO e FinOps), regras de SLO multi-burn-rate e alertas operacionais.
- Schedules do Velero e CronJobs de `pg_dump`.
- Variante do OTel Collector com Datadog em `k8s/apps-optional`.
- Terraform do Datadog: monitores, Watchdog, SLOs, dashboard e webhook.
- Workflows: Install ArgoCD, Self-Healing, DR Drill, Datadog Terraform e Manifests CI.

**Ambiente local** (`docker-compose.yaml`, `local/`): 12 containers.
- Os 3 serviços, Postgres, LocalStack (SQS e DynamoDB), um gateway que imita o Ingress, OTel Collector, Prometheus, Grafana, Loki, Promtail e Jaeger.
- Usa as mesmas regras e dashboards do cluster, copiados pelo `scripts/local/sync-observability.py`.
- Sobe com `./scripts/local/up.sh`.

## 5. Como operar uma sessão do AWS Academy

A sessão dura cerca de 4 h. Quando acaba, a AWS nega todas as chamadas (política `voc-cancel-cred`), mas **os recursos continuam existindo e cobrando**.

1. Learner Lab: **Start Lab**, depois **AWS Details > AWS CLI > Show**.
2. Em `~/.aws/credentials`, troque as 3 linhas **abaixo de `[aws_fiap]`**. Não cole o cabeçalho `[default]`.
3. `./scripts/local/sync-session.sh`: valida a credencial, atualiza os secrets `AWS_*` da organização e roda o Preflight.
4. Actions > **Terraform Apply** (~18 min). Com `trigger_argocd=true`, ele dispara o Install ArgoCD, que dispara os 3 builds. O ambiente fica pronto em ~40 min no total.
5. Validação: `BASE_URL=http://<ingress> ./scripts/local/smoke-test.sh`. O comando para achar o endereço está no `docs/DEPLOY.md`.
6. **Ao terminar:** Actions > **Terraform Destroy** com `confirm=destroy` (~12 min). A última etapa lista o que sobrou. O esperado é tudo zerado, exceto o bucket de state.

Acesso ao ArgoCD:
- O endereço está no resumo do workflow Install ArgoCD, ou em `kubectl -n argocd get svc argocd-server`.
- Usuário `admin`. Senha: `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`.

Acesso ao Grafana:
- `kubectl -n observability port-forward svc/kube-prometheus-stack-grafana 3000:80`.
- A senha está no SSM, em `/solidarytech/prod/observability/grafana-admin`.

Custo com o ambiente no ar: ~US$ 0,37 por hora. Forecast mensal: ~US$ 269.

## 6. Credenciais e segredos

**Secrets da organização no GitHub** (os 6 já estão cadastrados):

| Secret | Renovação | Observação |
|---|---|---|
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | **a cada sessão** | via `sync-session.sh` |
| `TF_STATE_BUCKET` | uma vez | `solidarytech-tfstate-142190180974` |
| `GITOPS_TOKEN` | expira em 01/01/2027 | PAT fine-grained do Alexander, só no repo `solidarytech-deploy`, com Contents e Actions em leitura e escrita. **Quem assumir deve gerar um PAT próprio e revogar o antigo.** |
| `BUDGET_EMAILS` | uma vez | lista JSON, ex.: `["email@exemplo.com"]` |

**SSM Parameter Store:**
- Os parâmetros do projeto (senhas dos bancos, token do chaos, senha do Grafana, conexões e configuração) são criados e apagados pelo Terraform.
- Os parâmetros do Datadog e o PAT do webhook (`/solidarytech/prod/datadog/*` e `/solidarytech/prod/github/webhook-pat`) são criados à mão na semana 7 e ficam entre sessões. Os comandos estão no `docs/DEPLOY.md`, seção 6.

**Nunca cole credenciais em chat ou em commit.** Os comandos do guia usam `read -s` ou o prompt do `gh secret set`, para o valor não ficar no histórico do shell.

**Conta do Academy:** hoje é `142190180974`, mas pode mudar se o laboratório mudar. O projeto não tem nenhum ID de conta fixo: a trava confere o Arn (`assumed-role/voclabs/`), e os nomes de recursos são derivados da conta ativa.

**State do bootstrap:** fica só na máquina local (`terraform/bootstrap/terraform.tfstate`, ignorado pelo git). Se ele se perder, rodar o bootstrap de novo funciona, porque o módulo reaproveita o bucket existente.

## 7. Máquina local (o que precisou ser configurado)

| Item | Detalhe |
|---|---|
| **Perfis AWS** | o `[default]` aponta para uma **conta corporativa**. Use sempre `export AWS_PROFILE=aws_fiap`. As travas do Terraform e do Preflight recusam outras contas. |
| Docker | é o Podman 5.7 emulando o Docker CLI. Precisou de: faixa `165536:65536` em `/etc/subuid` e `/etc/subgid` (feito com sudo), `systemctl --user enable --now podman.socket` e `log_driver = "k8s-file"` em `~/.config/containers/containers.conf`. |
| `gh` | autenticado como `auerhahn1`, com escopo `admin:org` (necessário para os secrets da organização) |

Quem assumir em outra máquina precisa de: AWS CLI v2, Terraform 1.10 ou mais novo, kubectl, gh, jq, Go 1.26 e Python 3.12 (só para rodar os testes localmente), e Docker ou Podman com compose.

## 8. Resultados medidos (para o relatório)

| Medida | Valor | Data |
|---|---|---|
| Tags FinOps | 57 e 56 recursos, **0 fora da política** | 02/12 e 03/12 |
| Terraform Apply | 6 camadas verdes de primeira (~18 min) | 02/12 e 03/12 |
| ArgoCD | 12/12 Applications `Synced/Healthy` | 02/12 e 03/12 |
| Smoke test pelo Load Balancer | 8/8, com dados no RDS, SQS e DynamoDB | 02/12 e 03/12 |
| Dashboards | 32/32 painéis com dados | 02/12 |
| Demo de chaos (30% de erros) | disponibilidade 70%, burn rate 179x, alertas entregues ao Alertmanager | 03/12 |
| Self-healing | **31 s**, erros de 10/40 para 0/40 | 03/12 |
| DR drill | **RTO de 52 s** (meta do PCN: 30 min), dados preservados | 03/12 |
| Destroy | 59 recursos removidos, sem sobras | 02/12 |
| Rightsizing (3 h de métricas) | uso p95: donation 3m CPU/16Mi, ngo 18m/70Mi, volunteer 13m/94Mi | 02/12 |

**Nenhum desses números tem print ainda.** As demos precisam ser refeitas com a tela gravando.

## 9. Problemas encontrados e como foram resolvidos

Servem de aviso para mudanças futuras. A lista completa está no `STATUS.md`.

| Problema | Solução |
|---|---|
| Uma política do Academy nega `s3:GetBucketObjectLockConfiguration`, e o `aws_s3_bucket` do Terraform falha em todo plan (provider 5.x e 6.x) | módulo `s3-bucket`: o bucket é criado pela AWS CLI dentro do Terraform; o resto continua declarativo |
| O laboratório mudou de conta e quebrou os IDs fixos | nenhum ID fixo: trava por Arn e nomes derivados |
| A tag `trivy-action@0.33.1` deixou de existir | action fixada por SHA (v0.36.0) |
| tflint estourava o limite de requisições do GitHub | `GITHUB_TOKEN` no download do plugin |
| ECR imutável recusava o push ao rodar o pipeline de novo | push é pulado se a imagem do commit já existe |
| Builds simultâneos davam conflito no commit de GitOps | fila (`concurrency`) e edição reaplicada sobre o main atual |
| Load Balancers, log group do EKS e ECR replicado sem tags | anotação no Service, log group criado pelo Terraform e template de criação do ECR |
| Chart do OTel Collector sem `serviceMonitor` | ServiceMonitor próprio em `k8s/observability` |
| Alertmanager não subia (matcher do Watchdog fora da rota) | indentação corrigida e validada renderizando o chart |
| Backup horário do Velero `PartiallyFailed` (`labelSelector: {}`) | linha removida; backup com 225/225 itens |
| ServiceMonitor do Grafana rejeitado (timeout maior que o intervalo) | `scrapeTimeout: 10s` |
| Spans de banco não apareciam no ngo-service | `cursor_factory` no pool, e não em cada cursor |
| Alerta de backup ficava ativo para sempre | `DRBackupRPOAtRisk`, pelo tempo desde o último backup bem-sucedido |
| Jobs de backup falharam na hora em que a sessão acabou | não é bug; foram apagados do histórico |

Lição aprendida: **validar o comportamento, não só a sintaxe.** Três dos bugs acima passaram por `kubeconform` e `helm template` e só apareceram ao conferir o estado real no cluster (fase do backup, Alertmanager conectado, recursos rejeitados pelo operator).

## 10. Pendências

**Semana 7, com o Datadog** (o roteiro está no `docs/DEPLOY.md`, seção 6, e no `docs/itsm.md`, seção 7):
1. Criar o trial do Datadog e gravar as chaves no SSM.
2. Ativar o collector com Datadog com dois `git mv` em `k8s/apps-optional`.
3. Configurar o JSM e o Slack, e rodar o workflow Datadog Terraform.
4. Confirmar o nome das métricas `trace.*` e ajustar `trace_operation` em `terraform/datadog/variables.tf` (repo deploy).
5. Testar o ciclo completo: Watchdog ou monitor, JSM, Slack, webhook e self-healing, medindo o MTTR.

**Sem depender do Datadog:**
- **Rightsizing:** aplicar o `scripts/rightsizing-report.sh` com pelo menos 1 dia de métricas e fazer o commit no overlay. Com 3 h, o limite sugerido de 31 MiB no donation-service é arriscado.
- **Forecast:** confirmar os preços no AWS Pricing Calculator.
- **Entregáveis:** gravar o vídeo; montar o relatório PDF com RMs, links e prints (`docs/relatorio.md` lista cada **[EVIDÊNCIA]**).

**Decisões em aberto:**

| Decisão | Contexto |
|---|---|
| Tracing entre serviços | os 3 serviços não chamam uns aos outros, então o Service Map do Datadog mostraria 3 serviços isolados. Proposta: o donation-service consulta o ngo-service para validar a ONG, com timeout curto e sem bloquear a doação. Isso muda o código do professor. |
| Como mostrar o error budget | o budget usa janela de 30 dias, mas o ambiente só tem horas de histórico, então qualquer incidente leva o valor muito abaixo de zero. Opções: limitar o gauge a -100% ou usar chaos fraco (0,5%) na demo. |
| Tempo do vídeo | o PDF diz "até 20 min" e também "pitch de 15 a 20 min". Perguntar no Discord do curso. O roteiro atual divide em 9 min de pitch e 10 de demo. |
| Prefix delegation no VPC CNI | os nodes usam 2-9% de CPU, mas estão no limite de 17 pods por node. Com prefix delegation dá para usar 2 nodes em vez de 3 (−US$ 30/mês). Ainda não aplicado. |
| Compose com restrições do cluster | o teste com sistema de arquivos só leitura passou; levar `read_only` e `user` para o `docker-compose.yaml` |

**Pequenas:** as imagens Python passam da meta de 150 MB (por causa das bibliotecas do OTel). A action `aws-actions/configure-aws-credentials@v4` gera um aviso de Node.js 20 descontinuado.

## 11. Combinados de trabalho

- **Não alterar o repo `hackathon-DCLT`**, que é do professor.
- Há outro analista no projeto: **antes de todo push, confira se o remoto tem commits novos** (`git fetch` e `git log HEAD..origin/main`). Até 03/12, os únicos commits de terceiros eram os de deploy feitos pelo próprio CI.
- Qualquer `terraform apply` ou `destroy`, e qualquer mudança em secrets, só depois de confirmar com o dono do projeto.
- Ao final de cada sessão do Academy, rodar o **Terraform Destroy** e conferir a tabela de sobras.

## 12. Estado em 03/12/2026 às 21:00 UTC

- O **ambiente está no ar** na conta `142190180974`. A sessão do laboratório termina por volta das 22:45 UTC. **Rode o Terraform Destroy** se não for continuar.
- Repos em dia, sem pendências locais: app em `d597f2a` e deploy em `759649f`.
- Próximo passo natural: aplicar o rightsizing e preparar a sessão de gravação das demos.
