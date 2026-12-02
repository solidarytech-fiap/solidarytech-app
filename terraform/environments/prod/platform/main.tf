# Plataforma: registries ECR e bucket de backup/DR na regiao secundaria.

data "aws_caller_identity" "current" {}

# Provider da regiao de DR com as mesmas tags FinOps.
provider "aws" {
  alias  = "dr"
  region = var.dr_region
  default_tags {
    tags = merge(local.finops_tags, { DRRole = "secondary" })
  }
}

module "ecr" {
  source       = "../../../modules/ecr"
  repositories = ["ngo-service", "donation-service", "volunteer-service"]
}

# Bucket de DR em us-west-2 (Velero + pg_dump). Modulo compativel com a SCP
# do Academy (ver modules/s3-bucket/main.tf).
module "backup_bucket" {
  source    = "../../../modules/s3-bucket"
  providers = { aws = aws.dr }

  # Nome do bucket e global e precisa ser unico. Como pode mudar o laboratorio
  # (muda a conta), derivamos de um hash curto da conta ativa. O workflow
  # 'Install ArgoCD' le este nome do SSM e parametriza a Application do
  # Velero, entao o manifesto no Git nao fica fixo.
  bucket_name     = "${var.name}-fiap-dr-backups-${substr(sha256(data.aws_caller_identity.current.account_id), 0, 10)}"
  region          = var.dr_region
  tags            = merge(local.finops_tags, { Service = "disaster-recovery", DRRole = "secondary", Purpose = "disaster-recovery" })
  expiration_days = 90
  force_destroy   = true # ambiente academico: destroy entre sessoes
}

# DR: replica todas as imagens para a regiao secundaria. Se us-east-1 cair,
# um cluster em us-west-2 consegue puxar as mesmas imagens (tag = SHA).
resource "aws_ecr_replication_configuration" "dr" {
  count = var.enable_ecr_replication ? 1 : 0

  replication_configuration {
    rule {
      # Sem repository_filter: replica todos os repositorios da conta.
      destination {
        region      = var.dr_region
        registry_id = data.aws_caller_identity.current.account_id
      }
    }
  }
}

# Os repositorios de destino da replicacao sao criados pela propria AWS em
# us-west-2. O template garante que eles nascam com as tags FinOps.
resource "aws_ecr_repository_creation_template" "replication" {
  count = var.enable_ecr_replication ? 1 : 0

  prefix               = "ROOT"
  description          = "Repositorios replicados para a regiao de DR"
  applied_for          = ["REPLICATION"]
  image_tag_mutability = "IMMUTABLE"

  resource_tags = merge(local.finops_tags, { Service = "container-registry", DRRole = "secondary" })
}

variable "enable_ecr_replication" {
  description = "Replica imagens ECR para a regiao de DR (desligue se o Academy negar)"
  type        = bool
  default     = true
}

resource "aws_ssm_parameter" "dr_config" {
  name = "/${var.name}/prod/config/dr"
  type = "String"
  value = jsonencode({
    BACKUP_BUCKET = module.backup_bucket.bucket_name
    BACKUP_REGION = var.dr_region
  })
  tags = { Service = "disaster-recovery" }
}

output "ecr_repository_urls" {
  value = module.ecr.repository_urls
}

output "backup_bucket" {
  value = module.backup_bucket.bucket_name
}

output "backup_bucket_region" {
  value = var.dr_region
}

module "academy_guard" {
  source = "../../../modules/academy-guard"
}
