# Management account: the organizational unit structure, preventive guardrails (SCPs),
# a tag policy for cost allocation, and one CloudTrail trail for every account.
#
# Prerequisites, done once: AWS Organizations with all features, the SERVICE_CONTROL_POLICY
# and TAG_POLICY policy types enabled on the root, and trusted access for CloudTrail.
# Accounts are created by AWS Control Tower Account Factory (or by hand) and moved into
# these OUs; this stack does not create accounts.

data "aws_organizations_organization" "this" {}

locals {
  root_id = data.aws_organizations_organization.this.roots[0].id

  platform_role_arn = "arn:aws:iam::*:role/${var.platform_role_name}"

  scps = {
    baseline = {
      description = "Every account: stay in the organization, no root user, audit logging stays on, approved regions only."
      content = templatefile("${path.module}/policies/baseline.json.tftpl", {
        allowed_regions   = jsonencode(var.allowed_regions)
        platform_role_arn = local.platform_role_arn
      })
      targets = { root = local.root_id }
    }
    workloads = {
      description = "Workload accounts: no internet gateways, encryption at rest required, S3 stays private."
      content = templatefile("${path.module}/policies/workloads.json.tftpl", {
        platform_role_arn = local.platform_role_arn
      })
      targets = { workloads = aws_organizations_organizational_unit.workloads.id }
    }
    sandbox = {
      description = "Sandbox accounts: no path to the corporate network, no long-term spending commitments."
      content     = file("${path.module}/policies/sandbox.json")
      targets     = { sandbox = aws_organizations_organizational_unit.sandbox.id }
    }
  }

  # Decode and re-encode: invalid JSON fails at plan time, and whitespace is removed so
  # the 5,120-character SCP limit is spent on statements, not indentation.
  scp_documents = { for name, scp in local.scps : name => jsonencode(jsondecode(scp.content)) }

  scp_attachments = merge([
    for name, scp in local.scps : {
      for target_name, target_id in scp.targets : "${name}-${target_name}" => {
        policy = name
        target = target_id
      }
    }
  ]...)
}

# --- Organizational units -----------------------------------------------------
#
#   Root
#   ├── Security        log archive, security tooling
#   ├── Infrastructure  network hub, shared services
#   ├── Workloads
#   │   ├── Prod
#   │   └── NonProd
#   └── Sandbox         experiments, isolated from the corporate network

resource "aws_organizations_organizational_unit" "security" {
  name      = "Security"
  parent_id = local.root_id
}

resource "aws_organizations_organizational_unit" "infrastructure" {
  name      = "Infrastructure"
  parent_id = local.root_id
}

resource "aws_organizations_organizational_unit" "workloads" {
  name      = "Workloads"
  parent_id = local.root_id
}

resource "aws_organizations_organizational_unit" "workloads_prod" {
  name      = "Prod"
  parent_id = aws_organizations_organizational_unit.workloads.id
}

resource "aws_organizations_organizational_unit" "workloads_nonprod" {
  name      = "NonProd"
  parent_id = aws_organizations_organizational_unit.workloads.id
}

resource "aws_organizations_organizational_unit" "sandbox" {
  name      = "Sandbox"
  parent_id = local.root_id
}

# --- Service control policies -------------------------------------------------

resource "aws_organizations_policy" "scp" {
  for_each = local.scps

  name        = "${var.name_prefix}-${each.key}"
  description = each.value.description
  type        = "SERVICE_CONTROL_POLICY"
  content     = local.scp_documents[each.key]
}

resource "aws_organizations_policy_attachment" "scp" {
  for_each = local.scp_attachments

  policy_id = aws_organizations_policy.scp[each.value.policy].id
  target_id = each.value.target
}

# --- Tag policy: consistent cost allocation tags ------------------------------

resource "aws_organizations_policy" "tags" {
  name        = "${var.name_prefix}-cost-allocation-tags"
  description = "Standard spelling and values for CostCenter, Environment and DataClassification."
  type        = "TAG_POLICY"
  content     = jsonencode(jsondecode(file("${path.module}/policies/tag-policy.json")))
}

resource "aws_organizations_policy_attachment" "tags" {
  policy_id = aws_organizations_policy.tags.id
  target_id = aws_organizations_organizational_unit.workloads.id
}

# --- Organization trail -------------------------------------------------------

resource "aws_cloudtrail" "org" {
  #checkov:skip=CKV2_AWS_10:Alerting on API activity belongs to GuardDuty and Security Hub, a next step in the README.
  #checkov:skip=CKV_AWS_252:Same: notifications come from the security tooling, not per-file SNS messages.
  name                          = "${var.name_prefix}-org-trail"
  s3_bucket_name                = var.log_bucket_name
  kms_key_id                    = var.log_kms_key_arn
  is_organization_trail         = true
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
}
