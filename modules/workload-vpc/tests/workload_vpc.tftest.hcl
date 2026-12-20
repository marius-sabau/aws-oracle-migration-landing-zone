mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-2" }
  }
}

variables {
  name                = "test"
  cidr_block          = "10.20.0.0/20"
  azs                 = ["us-east-2a", "us-east-2b", "us-east-2c"]
  transit_gateway_id  = "tgw-0123456789abcdef0"
  flow_log_bucket_arn = "arn:aws:s3:::example-org-logs"
}

run "three_private_tiers_and_no_internet_gateway" {
  command = plan

  assert {
    condition     = length(aws_subnet.this) == 9
    error_message = "Expected app, data and tgw subnets in each of three AZs."
  }

  assert {
    condition     = aws_subnet.this["app-us-east-2a"].cidr_block == "10.20.0.0/24" && aws_subnet.this["data-us-east-2c"].cidr_block == "10.20.6.0/24"
    error_message = "Subnet plan does not match the documented layout."
  }

  assert {
    condition     = aws_subnet.this["tgw-us-east-2b"].cidr_block == "10.20.15.16/28"
    error_message = "Transit Gateway subnets should be /28s at the top of the range."
  }

  assert {
    condition     = aws_route.default_to_tgw.destination_cidr_block == "0.0.0.0/0" && aws_route.default_to_tgw.transit_gateway_id == "tgw-0123456789abcdef0"
    error_message = "The default route must point at the Transit Gateway."
  }

  assert {
    condition     = length(aws_route_table_association.private) == 6
    error_message = "App and data subnets (not tgw subnets) use the private route table."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.service_name == "com.amazonaws.us-east-2.s3"
    error_message = "S3 gateway endpoint missing."
  }
}

run "rejects_small_vpc" {
  command = plan

  variables {
    cidr_block = "10.20.0.0/24"
  }

  expect_failures = [var.cidr_block]
}
