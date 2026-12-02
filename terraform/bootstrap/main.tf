# Bootstrap (executar UMA vez, localmente): cria o bucket do Terraform state.
#   export AWS_PROFILE=aws_fiap
#   cd terraform/bootstrap && terraform init && terraform apply
# State local (terraform.tfstate fica no .gitignore). Guarde-o e nao apague.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

locals {
  finops_tags = {
    Project     = "SolidaryTech"
    Environment = "Production"
    CostCenter  = "NGO-Core"
    ManagedBy   = "Terraform"
    Owner       = "solidarytech-fiap"
    Repository  = "solidarytech-fiap/solidarytech-app"
    Layer       = "bootstrap"
    Service     = "terraform-state"
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = local.finops_tags
  }
}

module "academy_guard" {
  source = "../modules/academy-guard"
}

# Modulo compativel com a SCP do Academy (ver modules/s3-bucket/main.tf).
# Sem lifecycle de expiracao: o state nunca pode expirar.
module "state_bucket" {
  source = "../modules/s3-bucket"

  bucket_name   = "solidarytech-tfstate-${module.academy_guard.account_id}"
  region        = "us-east-1"
  tags          = local.finops_tags
  force_destroy = false
}

output "state_bucket" {
  description = "Use como secret TF_STATE_BUCKET no GitHub"
  value       = module.state_bucket.bucket_name
}
