# Status do projeto

Atualize a cada sessão do AWS Academy (o ambiente é destruído entre sessões).

**Última validação completa na AWS:** 03/12/2026 (subida ponto a ponto). Primeira validação: 02/12/2026, conta `142190180974`, laboratório do AWS Academy. Ambiente destruído ao final (ver "Destroy").

| Fase | Status | Evidência coletada |
|---|---|---|
| 0. Bootstrap (bucket de state, PAT, org secrets) | [x] | bucket `solidarytech-tfstate-142190180974`; 6 secrets na org; Preflight verde |
| 1. Terraform Apply verde (6 camadas) | [x] | todas de primeira, incluindo o Budget (FinOps) |
| 2. CI dos 3 serviços verde, imagens no ECR | [x] | testes, lint, SAST, SCA, Trivy e push; GitOps atualizou o overlay |
| 3. ArgoCD: todas as Applications Synced/Healthy | [x] | 12/12 |
| 4. Smoke test via Ingress | [x] | 8/8 pelo Load Balancer público; dados no RDS, SQS e DynamoDB |
| 5. Dashboards Grafana com dados (Golden, SLO, FinOps) | [x] | 32/32 painéis com dados (conferido pela API do Grafana) |
| 6. Velero: backups no S3 us-west-2 + DR Drill com RTO medido | [x] | **drill com RTO de 50 s** (backup sob demanda). Os backups horários estavam `PartiallyFailed` até 03/12 (seletor vazio no Schedule); corrigido, backup do Schedule `Completed` 225/225 |
| 7. pg_dump a cada 15 min no S3 us-west-2 | [x] | `latest.dump` de donation_db e ngo_db no bucket de DR |
| 8. Rightsizing com dados reais (commit no overlay) | [ ] relatório gerado com 3 h; não aplicado | ver docs/finops.md, seção 2 |
| 9. Datadog: APM, Service Map, Watchdog, SLOs, monitores | [ ] semana 7 | |
| 10. JSM + Slack + self-healing ponta a ponta | [~] self-healing validado manualmente (2x); alertas chegando ao Alertmanager; falta JSM/Slack | MTTR da automação 31-32 s |
| 11. Vídeo gravado | [ ] | |
| 12. Relatório PDF | [ ] | os números abaixo já estão no docs/relatorio.md |

## Números medidos em 02/12/2026

Estes números ainda não têm print. Refaça as demos com a tela gravando na sessão do vídeo.

| Medida | Valor | Como foi medido |
|---|---|---|
| Recursos com tags FinOps | **57 recursos, 0 fora da política** (us-east-1 e us-west-2) | `scripts/check-tags.sh` |
| Pods no cluster | 35 rodando (4 da aplicação, 31 da plataforma) | `kubectl get pods -A` |
| Uso real dos nodes (3x t3.medium) | CPU 2-9%, memória 18-54% | `kubectl top nodes` |
| Demo de chaos (30% de erros no donation-service) | disponibilidade 5m caiu para **73%**, burn rate 1h chegou a **163x** | Prometheus, recording rules de SLO |
| Alertas disparados na demo | `DonationSLOAvailabilityBurnRate1h` e `ServiceHighErrorRate` | Prometheus `/alerts` |
| MTTR da automação (self-healing) | **~32 s** do disparo ao health check; erros de 12/40 para **0/40** requisições | workflow Self-Healing |
| Correlação log -> trace | **333** logs de erro com `trace_id` no Loki durante a demo | Loki |
| DR drill (perda do namespace) | **RTO de 50 s** (32 s apagando, 18 s restaurando); meta do PCN: 30 min | workflow DR Drill |
| Dados após o drill | preservados (doações continuam no RDS) | `GET /donation/donations` |
| Destroy | **59 recursos destruídos** em ~12 min; inventário final 0 em tudo, exceto o bucket de state | workflow Terraform Destroy |

## Segunda rodada das demos (03/12/2026, com o Alertmanager funcionando)

| Medida | Valor |
|---|---|
| Demo de chaos (30% de erros) | disponibilidade 5m caiu para **70%**, burn rate 1h chegou a **179x** |
| Alertas disparados | `DonationSLOAvailabilityBurnRate1h` e `ServiceHighErrorRate`, **entregues ao Alertmanager** |
| Self-healing | **31 s** do disparo ao health check; erros de 10/40 para **0/40** |
| Resolução automática dos alertas | o de 1 h se resolveu com a janela curta (5 min) limpa; o de 6 h segue ativo até a janela curta de 30 min sair do incidente (comportamento esperado do multi-janela) |
| Correlação log -> trace | 300 logs de erro com `trace_id` no Loki |
| DR drill | **RTO de 52 s** (33 s apagando, 19 s restaurando); backup de 227 itens sem erros; 12/12 Applications Healthy e auto-sync reativado; dados preservados no RDS (maior id de doação seguiu de 1651 para 1652) |

## Problemas encontrados na validação (e corrigidos)

| Problema | Correção |
|---|---|
| SCP do Academy nega `s3:GetBucketObjectLockConfiguration`; o recurso `aws_s3_bucket` falha em todo plan | módulo `s3-bucket` (bucket criado pela AWS CLI dentro do Terraform) |
| Troca de laboratório mudou o ID da conta | nenhum ID fixo: `academy-guard` valida o Arn `voclabs`; nomes derivados da conta ativa |
| Builds simultâneos davam conflito no commit de GitOps | `reusable-gitops`: concurrency group e edição reaplicada sobre o main atual |
| `check-tags.sh` acusava 16 recursos fora da política sem estarem | separador `|` no lugar de tab |
| Alerta de backup ficava disparado para sempre por falhas antigas no histórico | `DRBackupRPOAtRisk`, baseado no tempo desde o último backup bem-sucedido |
| Painel de 5xx mostrava "No data" quando não havia erros | query devolve 0% sem erros |
| Schedule horário do Velero com `labelSelector: {}`: o Velero converte para `<none>` e todas as listagens falhavam (backup `PartiallyFailed`, 144 erros) | linha removida; backup do Schedule `Completed` 225/225 |
| Matcher do Watchdog fora da rota (erro de indentação introduzido na revisão): o operator rejeitava a configuração e o Alertmanager nunca subia | matcher dentro da rota; Alertmanager conectado, 0 alertas além do Watchdog |
| ServiceMonitor do Grafana com `scrapeTimeout` 30 s maior que o intervalo de 15 s: rejeitado pelo operator | `scrapeTimeout: 10s` |
| Sessão do Learner Lab encerra sozinha (~4 h) e nega todas as chamadas (`voc-cancel-cred`) | renovar credenciais e rodar `scripts/local/sync-session.sh`; os recursos continuam existindo |

## Pendências
- Rightsizing: aplicar os valores do `rightsizing-report.sh` com pelo menos 1 dia de métricas (com 3 h, o limite sugerido de 31 MiB no donation é arriscado).
- Datadog (semana 7): confirmar o nome das métricas `trace.*` (`trace_operation` em `terraform/datadog/variables.tf`).
- Decisões em aberto: tracing entre serviços, como mostrar o error budget no vídeo, divisão de tempo do vídeo, prefix delegation (2 nodes em vez de 3).
