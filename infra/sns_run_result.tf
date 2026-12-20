# The topic lambdas/notify_run_result.py publishes each run's result to, and its email subscribers.
# SNS sends each address a confirmation email. An address receives nothing until it is confirmed.

# A customer managed key encrypts the topic at rest and rotates yearly. Its default key policy lets
# IAM grant it, so the pipeline role's EncryptRunResult statement grants the key beside sns:Publish.
resource "aws_kms_key" "run_result" {
  description         = "Encrypts the ${var.name_prefix}-run-result SNS topic at rest"
  enable_key_rotation = true
}

resource "aws_kms_alias" "run_result" {
  name          = "alias/${var.name_prefix}-run-result"
  target_key_id = aws_kms_key.run_result.key_id
}

resource "aws_sns_topic" "run_result" {
  name              = "${var.name_prefix}-run-result"
  kms_master_key_id = aws_kms_key.run_result.arn
}

resource "aws_sns_topic_subscription" "run_result_email" {
  for_each = toset(var.notification_emails)

  topic_arn = aws_sns_topic.run_result.arn
  protocol  = "email"
  endpoint  = each.value
}
