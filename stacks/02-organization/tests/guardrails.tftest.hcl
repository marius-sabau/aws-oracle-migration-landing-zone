mock_provider "aws" {
  mock_data "aws_organizations_organization" {
    defaults = {
      id                = "o-exampleorg1"
      master_account_id = "111122223333"
      roots = [{
        id           = "r-ex12"
        arn          = "arn:aws:organizations::111122223333:root/o-exampleorg1/r-ex12"
        name         = "Root"
        policy_types = []
      }]
    }
  }
}

variables {
  log_bucket_name = "example-org-logs-444455556666-us-east-2"
  log_kms_key_arn = "arn:aws:kms:us-east-2:444455556666:key/11111111-2222-3333-4444-555555555555"
}

run "scps_are_valid_and_within_size_limit" {
  command = plan

  assert {
    condition     = alltrue([for doc in values(local.scp_documents) : length(doc) <= 5120])
    error_message = "An SCP is over the 5,120 character limit."
  }

  assert {
    condition     = jsondecode(local.scp_documents.baseline).Statement[3].Condition.StringNotEquals["aws:RequestedRegion"] == ["us-east-2", "us-east-1"]
    error_message = "The region guardrail should list exactly the allowed regions."
  }

  assert {
    condition     = length(aws_organizations_policy_attachment.scp) == 3
    error_message = "Expected baseline on the root, workloads on Workloads, sandbox on Sandbox."
  }

  assert {
    condition     = aws_organizations_policy_attachment.scp["baseline-root"].target_id == "r-ex12"
    error_message = "Baseline guardrails belong on the root."
  }
}

run "organization_trail_covers_every_account_and_region" {
  command = plan

  assert {
    condition     = aws_cloudtrail.org.is_organization_trail && aws_cloudtrail.org.is_multi_region_trail && aws_cloudtrail.org.enable_log_file_validation
    error_message = "The trail must be organization-wide, multi-region and tamper-evident."
  }
}
