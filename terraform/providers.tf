provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "TodoApp"
      Environment = var.environment
      ManagedBy   = "Terraform"
      Repository  = "github.com/hoanganh-p/aws-3-tier-ha-infrastructure"
    }
  }
}

provider "random" {}
provider "template" {}