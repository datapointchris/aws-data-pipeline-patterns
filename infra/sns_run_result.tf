# The topic lambdas/notify_run_result.py publishes each run's result to, and its email subscribers.
# SNS sends each address a confirmation email. An address receives nothing until it is confirmed.

resource "aws_sns_topic" "run_result" {
  name = "${var.name_prefix}-run-result"
}

resource "aws_sns_topic_subscription" "run_result_email" {
  for_each = toset(var.notification_emails)

  topic_arn = aws_sns_topic.run_result.arn
  protocol  = "email"
  endpoint  = each.value
}
