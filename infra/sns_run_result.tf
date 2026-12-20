# The topic lambdas/notify_run_result.py publishes each run's result to, and its email subscribers.
# SNS sends each address a confirmation email. An address receives nothing until it is confirmed.

# The AWS managed SNS key encrypts the topic at rest. Its key policy lets any principal in the account
# use it through SNS, so the pipeline role publishes with no KMS statement of its own. An AWS service
# that publishes directly, such as EventBridge, could not use this key.
resource "aws_sns_topic" "run_result" {
  name              = "${var.name_prefix}-run-result"
  kms_master_key_id = "alias/aws/sns"
}

resource "aws_sns_topic_subscription" "run_result_email" {
  for_each = toset(var.notification_emails)

  topic_arn = aws_sns_topic.run_result.arn
  protocol  = "email"
  endpoint  = each.value
}
