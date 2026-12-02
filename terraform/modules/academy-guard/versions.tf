terraform {
  required_version = ">= 1.10"
  # NAO declaramos required_providers aqui para herdar o provider aws da camada,
  # senao Terraform cria uma segunda configuracao do provider e falha com
  # "A configuration for ... was already given".
}
