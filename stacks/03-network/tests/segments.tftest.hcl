mock_provider "aws" {}

# Give the segment route tables known IDs at plan time so routing can be asserted.
override_resource {
  target          = aws_ec2_transit_gateway_route_table.segment["prod"]
  override_during = plan
  values          = { id = "tgw-rtb-prod" }
}

override_resource {
  target          = aws_ec2_transit_gateway_route_table.segment["nonprod"]
  override_during = plan
  values          = { id = "tgw-rtb-nonprod" }
}

override_resource {
  target          = aws_ec2_transit_gateway_route_table.segment["shared"]
  override_during = plan
  values          = { id = "tgw-rtb-shared" }
}

variables {
  share_with_ou_arns  = ["arn:aws:organizations::111122223333:ou/o-exampleorg1/ou-ex12-abcdefgh"]
  flow_log_bucket_arn = "arn:aws:s3:::example-org-logs"
  vpn = {
    customer_gateway_ip = "203.0.113.10"
    bgp_asn             = 65010
  }
  workload_attachments = {
    finance-erp-prod = {
      attachment_id = "tgw-attach-0aaaaaaaaaaaaaaa1"
      segment       = "prod"
    }
    finance-erp-test = {
      attachment_id = "tgw-attach-0bbbbbbbbbbbbbbb2"
      segment       = "nonprod"
    }
  }
}

run "prod_and_nonprod_are_isolated" {
  command = plan

  assert {
    condition     = length(aws_ec2_transit_gateway_route_table.segment) == 3
    error_message = "Expected prod, nonprod and shared segments."
  }

  assert {
    condition     = length(aws_ec2_transit_gateway_route_table_propagation.workload) == 2
    error_message = "Each workload attachment propagates exactly once."
  }

  assert {
    condition     = alltrue([for p in aws_ec2_transit_gateway_route_table_propagation.workload : p.transit_gateway_route_table_id == "tgw-rtb-shared"])
    error_message = "Workload routes may only propagate into the shared segment."
  }

  assert {
    condition     = aws_ec2_transit_gateway_route_table_association.workload["finance-erp-prod"].transit_gateway_route_table_id == "tgw-rtb-prod" && aws_ec2_transit_gateway_route_table_association.workload["finance-erp-test"].transit_gateway_route_table_id == "tgw-rtb-nonprod"
    error_message = "Each workload attachment is associated with its own segment."
  }

  assert {
    condition     = length(aws_ec2_transit_gateway_route_table_propagation.vpn) == 2
    error_message = "On-premises routes should reach both workload segments."
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 3
    error_message = "One NAT gateway per AZ by default."
  }
}

run "single_nat_gateway_for_non_production" {
  command = plan

  variables {
    nat_gateway_per_az = false
    vpn                = null
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1 && length(aws_vpn_connection.dc) == 0
    error_message = "Expected one NAT gateway and no VPN."
  }
}

run "rejects_unknown_segment" {
  command = plan

  variables {
    workload_attachments = {
      oops = {
        attachment_id = "tgw-attach-0ccccccccccccccc3"
        segment       = "dev"
      }
    }
  }

  expect_failures = [var.workload_attachments]
}
