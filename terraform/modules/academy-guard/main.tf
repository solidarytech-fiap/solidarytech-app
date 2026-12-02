# Trava de ambiente (sem ID de conta fixo, igual ao padrao do togglemaster):
# recusa rodar se a credencial nao for do AWS Academy (Arn com 'voclabs').
# Assim a troca de laboratorio nao exige editar codigo.
#
# Usa o provider aws herdado da camada (nao declara required_providers aqui).

data "aws_caller_identity" "current" {}

locals {
  is_academy = can(regex("assumed-role/voclabs/", data.aws_caller_identity.current.arn))
}

check "academy_credential" {
  assert {
    condition     = local.is_academy
    error_message = "Credencial fora do AWS Academy (Arn=${data.aws_caller_identity.current.arn}). Execute: export AWS_PROFILE=aws_fiap"
  }
}

output "account_id" {
  description = "Conta ativa (para nomes derivados)"
  value       = data.aws_caller_identity.current.account_id
}

output "arn" {
  value = data.aws_caller_identity.current.arn
}
