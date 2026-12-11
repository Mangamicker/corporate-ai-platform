terraform {
  backend "s3" {
    key          = "state-store/terraform.tfstate"
    region       = "us-east-2"
    use_lockfile = true
    encrypt      = true
  }
}
