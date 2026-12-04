# Partial configuration. The bucket and key differ per environment, so they are given at init:
#
#   terraform init \
#     -backend-config="bucket=<state-bucket>" \
#     -backend-config="key=aws-data-pipeline-patterns/<environment>.tfstate" \
#     -backend-config="region=<region>"
terraform {
  backend "s3" {}
}
