# Run this stack with credentials for the account named in its README section,
# for example an IAM Identity Center profile: AWS_PROFILE=<profile> terraform plan
provider "aws" {
  region = var.region

  default_tags {
    tags = var.tags
  }
}
