# Bucket S3 compativel com o AWS Academy.
#
# Por que nao usar aws_s3_bucket: o provider AWS (5.x e 6.x) sempre le a
# configuracao de Object Lock ao criar/atualizar o recurso, e o AWS Academy
# tem uma SCP que nega s3:GetBucketObjectLockConfiguration. O resultado e
# "AccessDenied ... explicit deny in a service control policy" em todo plan.
#
# Solucao: o bucket e criado/removido pela AWS CLI dentro do proprio Terraform
# (terraform_data + local-exec, idempotente). Toda a configuracao continua
# declarativa em recursos que nao leem Object Lock.

locals {
  tagging = jsonencode({ TagSet = [for k, v in var.tags : { Key = k, Value = v }] })
}

resource "terraform_data" "bucket" {
  # Recria se nome/regiao mudarem. input fica disponivel para o destroy.
  triggers_replace = [var.bucket_name, var.region]
  input = {
    name          = var.bucket_name
    region        = var.region
    force_destroy = var.force_destroy
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = { B = var.bucket_name, R = var.region }
    command     = <<-EOT
      set -euo pipefail
      if aws s3api head-bucket --bucket "$B" --region "$R" >/dev/null 2>&1; then
        echo "bucket $B ja existe"
      elif [ "$R" = "us-east-1" ]; then
        aws s3api create-bucket --bucket "$B" --region "$R" >/dev/null
      else
        aws s3api create-bucket --bucket "$B" --region "$R" \
          --create-bucket-configuration LocationConstraint="$R" >/dev/null
      fi
      aws s3api wait bucket-exists --bucket "$B" --region "$R"
    EOT
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-c"]
    environment = {
      B = self.input.name
      R = self.input.region
      F = tostring(self.input.force_destroy)
    }
    command = <<-EOT
      set -euo pipefail
      aws s3api head-bucket --bucket "$B" --region "$R" >/dev/null 2>&1 || { echo "bucket $B ja removido"; exit 0; }
      if [ "$F" = "true" ]; then
        # Bucket versionado: apaga todas as versoes e delete markers.
        while :; do
          aws s3api list-object-versions --bucket "$B" --region "$R" --max-items 1000 --output json > /tmp/versions-$B.json
          jq '{Objects: [(.Versions // [])[], (.DeleteMarkers // [])[] | {Key, VersionId}], Quiet: true}' /tmp/versions-$B.json > /tmp/delete-$B.json
          [ "$(jq '.Objects | length' /tmp/delete-$B.json)" -eq 0 ] && break
          aws s3api delete-objects --bucket "$B" --region "$R" --delete "file:///tmp/delete-$B.json" >/dev/null
        done
      fi
      aws s3api delete-bucket --bucket "$B" --region "$R"
    EOT
  }
}

# Tags FinOps (default_tags do provider nao alcancam um bucket criado pela CLI).
resource "terraform_data" "tags" {
  triggers_replace = [local.tagging]
  depends_on       = [terraform_data.bucket]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = { B = var.bucket_name, R = var.region, T = local.tagging }
    command     = "aws s3api put-bucket-tagging --bucket \"$B\" --region \"$R\" --tagging \"$T\""
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = var.bucket_name
  versioning_configuration {
    status = "Enabled"
  }
  depends_on = [terraform_data.bucket]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = var.bucket_name
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
  depends_on = [terraform_data.bucket]
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = var.bucket_name
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
  depends_on              = [terraform_data.bucket]
}

# FinOps: backups antigos vao para classe mais barata e expiram.
resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count  = var.expiration_days > 0 ? 1 : 0
  bucket = var.bucket_name

  rule {
    id     = "retention"
    status = "Enabled"
    filter {}

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    expiration {
      days = var.expiration_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

# Somente HTTPS.
resource "aws_s3_bucket_policy" "tls_only" {
  bucket = var.bucket_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = ["arn:aws:s3:::${var.bucket_name}", "arn:aws:s3:::${var.bucket_name}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.this]
}
