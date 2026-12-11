terraform {
  backend "s3" {
    key          = "platform/terraform.tfstate"
    region       = "us-east-2"
    use_lockfile = true
    encrypt      = true
  }
}
