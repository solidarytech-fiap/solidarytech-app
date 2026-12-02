variable "bucket_name" {
  type = string
}

variable "region" {
  description = "Regiao do bucket (usada pela AWS CLI na criacao)"
  type        = string
}

variable "tags" {
  description = "Tags aplicadas no bucket (inclua as tags FinOps obrigatorias)"
  type        = map(string)
}

variable "expiration_days" {
  description = "Expira objetos apos N dias (0 desliga o lifecycle; use 0 no bucket de state)"
  type        = number
  default     = 0
}

variable "force_destroy" {
  description = "No destroy, apaga todas as versoes antes de remover o bucket"
  type        = bool
  default     = false
}
