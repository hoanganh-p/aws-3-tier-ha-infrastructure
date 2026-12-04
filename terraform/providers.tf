provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "TodoApp"
      Environment = var.environment
      ManagedBy   = "Terraform"
      Repository  = "github.com/hoanganh-p/todo-app-aws-ec2"
    }
  }
}

provider "random" {}
provider "template" {}