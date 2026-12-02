terraform {
  required_version = ">= 1.5"

  backend "s3" {
    bucket         = "shopops-tfstate-737305983202-us-east-1"
    key            = "shopops/persistent/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "shopops-tfstate-lock"
    encrypt        = true
  }
}
