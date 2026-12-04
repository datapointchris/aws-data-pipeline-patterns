# Sends every main execution that ends FAILED, TIMED_OUT or ABORTED to the notify Lambda.
#
# This rule replaces a Catch in the state machine. A Catch covers only the states it wraps. It never
# runs when the execution times out or someone stops it, and States.ALL does not match
# States.Runtime. Step Functions emits this event for every way a Standard execution can end.
#
# The rule matches the main state machine only. The child executions emit their own events, and a
# child's failure fails main too, so matching both would email one failure twice.

resource "aws_cloudwatch_event_rule" "main_run_failed" {
  name        = "${var.name_prefix}-main-run-failed"
  description = "A main state machine execution ended FAILED, TIMED_OUT or ABORTED."

  event_pattern = jsonencode({
    source        = ["aws.states"]
    "detail-type" = ["Step Functions Execution Status Change"]
    detail = {
      status          = ["FAILED", "TIMED_OUT", "ABORTED"]
      stateMachineArn = [aws_sfn_state_machine.main.arn]
    }
  })
}

resource "aws_cloudwatch_event_target" "main_run_failed_notify" {
  rule = aws_cloudwatch_event_rule.main_run_failed.name
  arn  = aws_lambda_function.notify_run_result.arn
}

resource "aws_lambda_permission" "main_run_failed_notify" {
  statement_id  = "AllowMainRunFailedRule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.notify_run_result.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.main_run_failed.arn
}
