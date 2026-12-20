# Plans the whole workload stack, modules included, against a mocked provider.

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "777788889999" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-2" }
  }
}

variables {
  transit_gateway_id  = "tgw-0123456789abcdef0"
  flow_log_bucket_arn = "arn:aws:s3:::example-org-logs"
  migration = {
    source_service_name = "FINPRD.example.internal"
    source_secret_arn   = "arn:aws:secretsmanager:us-east-2:777788889999:secret:dms-source-abc123"
    target_secret_arn   = "arn:aws:secretsmanager:us-east-2:777788889999:secret:dms-target-def456"
    schemas             = ["GL", "AP", "AR"]
  }
}

run "stack_plans_end_to_end" {
  command = plan

  assert {
    condition     = module.oracle.parameter_group_family == "oracle-ee-cdb-19"
    error_message = "Default target should be Enterprise Edition 19c, multitenant."
  }

  assert {
    condition     = toset([for r in jsondecode(module.dms.table_mappings).rules : r["object-locator"]["schema-name"] if r["rule-action"] == "include"]) == toset(["GL", "AP", "AR"])
    error_message = "Every requested schema should be selected for replication."
  }

  assert {
    condition     = length(aws_budgets_budget.monthly) == 0
    error_message = "No budget without alert recipients."
  }
}

run "budget_when_recipients_are_given" {
  command = plan

  variables {
    budget_alert_emails = ["finance-it-cloud@example.com"]
  }

  assert {
    condition     = length(aws_budgets_budget.monthly) == 1
    error_message = "Expected a monthly budget."
  }
}
